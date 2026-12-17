// Opt-in is local to the phone. Upgrading the scripts never broadens access.
const telegramPath = pathFor('telegram-banners-v1')
const testPath = pathFor('last-banner-test-v1')
const channels = apps.filter(([key])=>previewSources.has(key))
const removeFlag = path => { if (fm.fileExists(path)) fm.remove(path) }
const prefix = key => 'aw.'+key+'.'
const testID = key => prefix(key)+'test'
const heading = p => [...new Set([p.title,p.subtitle].filter(Boolean))].join(' · ')
const testBody = 'This is a test. Tap to open A-Worthy Inbox.'
const issuePath = pathFor('last-capture-issue-v1')
const reasons = {
  empty:'Missing app identifier',
  format:'Unexpected Shortcuts format',
  source:'Unrecognised app identifier',
  name:'App name instead of bundle ID',
  delivery:'Could not schedule alert'
}
// Never persist rejected parameters. Keep only the latest fixed issue code
// and time, separate from inbox entries, so a skipped input is diagnosable.
function noteIssue(code) {
  try {
    if (readTime(allPath) || readTime(telegramPath))
      fm.writeString(issuePath,JSON.stringify({time:Date.now(),code}))
  } catch (_) {} // A failed diagnostic must not generate another alert.
}
function latestIssue(since) {
  try {
    if (!fm.fileExists(issuePath)) return ''
    const {time,code}=JSON.parse(fm.readString(issuePath))
    if (!(time>=since && time>Date.now()-lifetime)) {
      removeFlag(issuePath)
      return ''
    }
    if (Object.prototype.hasOwnProperty.call(reasons,code))
      return '\n\nLatest issue · '+new Date(time).toLocaleString()+'\n'+reasons[code]
  } catch (_) {}
  return ''
}

async function banner(channel, saved, trigger) {
  const [key, name] = channel
  const n = new Notification()
  n.identifier = saved ? prefix(key)+saved.id : testID(key)
  n.threadIdentifier = 'aw.'+key
  n.title = 'A-Worthy · '+name
  n.openURL = 'scriptable:///run?scriptName=A-Worthy%20Inbox'
  n.sound = null
  if (saved) {
    const context = heading(saved.preview)
    if (context) n.subtitle = context
    n.body = saved.preview.body || 'New '+name+' notification'
  } else {
    n.subtitle = 'Banner test'
    n.body = testBody
    n.setTriggerDate(trigger)
  }
  await n.schedule()
}

async function info(title, text) {
  const alert = new Alert()
  alert.title = title
  alert.message = text
  alert.addAction('OK')
  await alert.presentAlert()
}

// Compare on this phone only. Test notifications never get inbox records
// and cannot be counted as incoming messages.
async function showStatus(active, since, extra) {
  const delivered = new Map((await Notification.allDelivered()).map(n=>[n.identifier,n]))
  const testStart = readTime(testPath)
  const live = entries(true).filter(x=>x.t>=since)
  const lines = active.map(([key,name])=>{
    const rows = live.filter(x=>x.app===key && (!extraSources.has(key) || x.t>=extra))
    let matches=0, previews=0
    for (const row of rows) {
      const n = delivered.get(prefix(key)+row.id)
      if (!n || n.title!=='A-Worthy · '+name) continue
      matches++
      if (row.body && n.body===row.body && (n.subtitle||'')===heading(row)) previews++
    }
    const sample = delivered.get(testID(key))
    const ok = testStart && sample && +sample.deliveryDate>=testStart &&
      sample.title==='A-Worthy · '+name && sample.body===testBody
    return name+'  '+rows.length+' / '+matches+' / '+previews+'   '+(ok?'✓':'–')
  })
  await info('Delivery check','Received / delivered / text\n✓ = test delivered separately\n\n'+
    lines.join('\n')+latestIssue(since)+'\n\nCounts start when enabled. Cleared alerts no longer count as delivered.')
}

async function manageBanners() {
  const all = readTime(allPath)
  const since = all || readTime(telegramPath)
  const extra = extraSince()
  const active = channels.filter(([key])=>extraSources.has(key) ? extra : (all || key==='telegram'))
  const menu = new Alert()
  menu.title = 'A-Worthy Capture'
  menu.message = (extra ? 'All eight apps are on.' :
    all ? 'WhatsApp, Telegram, Messages and Mail are on.' :
    since ? 'Telegram is on.' : 'Enable WhatsApp, Telegram, Messages and Mail on this iPhone.')+
    ' Keep Notification Centre on. Restore original banners before stopping. Tests start after 12 seconds.'
  const actions = []
  function option(id,label) { actions.push(id); menu.addAction(label) }
  if (since) option('check','Check delivery')
  if (!all) option('four','Enable original four apps')
  if (since) {
    option('test',extra ? 'Send eight test banners' : all ? 'Send four test banners' : 'Send test banner')
    if (extra) option('restore','Keep original four apps')
    else if (all) option('telegram','Keep only Telegram')
    option('stop','Stop all pop-ups')
    if (all && !extra) option('eight','Add Facebook, Instagram, ChatGPT and Claude')
    if (readTime(testPath)) option('clear','Clear test alerts')
  }
  menu.addCancelAction('Cancel')
  const action = actions[await menu.presentAlert()]
  if (!action) return
  if (action==='four' || action==='eight') {
    if (action==='four') removeFlag(eightPath)
    fm.writeString(action==='four'?allPath:eightPath,String(Date.now()))
    return
  }
  if (action==='check') return await showStatus(active,since,extra)
  const ids = active.map(([key])=>testID(key))
  if (action==='clear') {
    await Notification.removePending(ids)
    await Notification.removeDelivered(ids)
    removeFlag(testPath)
    return
  }
  if (action!=='test') {
    if (action==='telegram') fm.writeString(telegramPath,String(Date.now()))
    if (action==='stop') removeFlag(telegramPath)
    removeFlag(eightPath)
    if (action!=='restore') removeFlag(allPath)
    removeFlag(testPath)
    removeFlag(issuePath)
    await Notification.removePending(ids)
    return
  }
  const start=Date.now()
  fm.writeString(testPath,String(start))
  const failed=[]
  for (const [i, channel] of active.entries()) {
    try { await banner(channel, null, new Date(start+12000+i*5500)) }
    catch (_) { failed.push(channel[1]) }
  }
  if (failed.length) await info('Test failed',failed.join(', ')+'. Check Scriptable notification permissions.')
}

if (!config.runsInApp || args.shortcutParameter != null) {
  const saved = capture(args.shortcutParameter, noteIssue)
  const channel = saved && channels.find(([key])=>key===saved.app)
  if (channel && saved.fullInput && (extraSources.has(saved.app) ? extraSince() : readTime(allPath) ||
      (saved.app==='telegram' && readTime(telegramPath)))) {
    try { await banner(channel, saved) } catch (_) {
      noteIssue('delivery')
    }
  }
} else {
  await manageBanners()
}
Script.complete()
