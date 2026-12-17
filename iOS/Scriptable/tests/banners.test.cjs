// Exercise the phone script in memory. No deployed files, device or real alerts.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const AsyncFunction = Object.getPrototypeOf(async () => {}).constructor
const source = JSON.parse(fs.readFileSync(path.join(__dirname, '../build/A-Worthy Capture.scriptable'), 'utf8')).script
const run = new AsyncFunction('FileManager', 'config', 'args', 'Script', 'Notification', 'Alert', 'console', source)
const root = '/Private/AWInbox-v1/'
const files = new Map()
const fm = {
  libraryDirectory: () => '/Private',
  joinPath: (base, name) => base + '/' + name,
  createDirectory() {},
  fileExists: name => files.has(name),
  listContents: dir => [...files.keys()].filter(f => f.startsWith(dir + '/')).map(f => f.slice(dir.length + 1)),
  readString: name => files.get(name),
  writeString(name, value) {
    assert(name.startsWith(root))
    files.set(name, value)
  },
  remove: name => files.delete(name)
}
const receipts = () => [...files.keys()].filter(name => name.endsWith('.aw'))
const scheduled = [], prompts = [], delivered = [], warnings = []
let choice, deny = false, attempts = 0, inspections = 0
class Alert {
  addAction() {}
  addCancelAction() {}
  addDestructiveAction() {}
  async presentAlert() {
    prompts.push([this.title, this.message].join(' '))
    const selected = choice
    choice = -1
    return selected
  }
}
class Notification {
  setTriggerDate(date) { this.trigger = date }
  async schedule() {
    attempts++
    if (deny) throw new Error('Synthetic notification permission error')
    scheduled.push(this)
  }
  static async allDelivered() { inspections++; return delivered.slice() }
  static async removePending(ids) { removed.push(...ids) }
  static async removeDelivered(ids) { removed.push(...ids) }
}
const invoke = (runsInApp, shortcutParameter) => run(
  {local: () => fm}, {runsInApp}, {shortcutParameter}, {complete() {}}, Notification, Alert,
  {warn: (...args) => warnings.push(args.join(' '))}
)
const manual = index => { choice = index; return invoke(true, null) }
const incoming = text => invoke(false, text)
const apps = [
  ['whatsapp', 'WhatsApp', 'net.whatsapp.WhatsApp'],
  ['telegram', 'Telegram', 'ph.telegra.Telegraph'],
  ['messages', 'Messages', 'com.apple.MobileSMS'],
  ['mail', 'Mail', 'com.apple.mobilemail']
]
const extras = [
  ['chatgpt', 'ChatGPT', 'com.openai.chat'],
  ['facebook', 'Facebook', 'com.facebook.Facebook'],
  ['instagram', 'Instagram', 'com.burbn.instagram'],
  ['claude', 'Claude', 'com.anthropic.claude']
]
const allApps = [...apps, ...extras]
// Calendar keeps its original slot (5) and never gets previews.
const storageOrder = [...apps, extras[0], null, ...extras.slice(1)]
const telegram = apps[1]
const trialFlag = root + 'telegram-banners-v1'
const fourFlag = root + 'four-app-banners-v1'
const eightFlag = root + 'eight-app-banners-v1'
const issue = root + 'last-capture-issue-v1'
const removed = []
const fields = id => [id, 'Example Sender', 'Example Group', 'Example\n body |AW2| 🎨'].join('|AW2|')
const receiveAll = () => Promise.all(apps.map(([, , id]) => incoming(fields(id))))

function checkBanner(n, [key, label]) {
  assert.equal(n.title, 'A-Worthy · ' + label)
  assert.equal(n.threadIdentifier, 'aw.' + key)
  assert.equal(n.sound, null)
  assert(n.badge == null, 'leave app badges alone')
  assert.equal(n.openURL, 'scriptable:///run?scriptName=A-Worthy%20Inbox')
  assert(!JSON.stringify(n.userInfo || {}).includes('Example'))
}

function checkLive(n, app) {
  checkBanner(n, app)
  const prefix = 'aw.' + app[0] + '.'
  assert(n.identifier.startsWith(prefix))
  const id = n.identifier.slice(prefix.length)
  assert.match(id, /^\d{13}-[0-46-8]-[a-z0-9]{8}$/)
  assert.equal(Number(id.split('-')[1]), storageOrder.indexOf(app))
  const record = JSON.parse(files.get(root + id + '.aw'))
  assert.equal(n.subtitle, record.title + ' · ' + record.subtitle)
  assert.equal(n.body, 'Example body |AW2| 🎨')
  assert.equal(n.body, record.body)
  assert.equal(n.trigger, undefined)
}

async function checkSamples(index, sources) {
  const count = receipts().length
  const start = scheduled.length
  await manual(index)
  const samples = scheduled.slice(start)
  assert.equal(samples.length, sources.length)
  assert.equal(new Set(samples.map(n => +n.trigger)).size, sources.length, 'stagger test banners')
  for (const app of sources) {
    const sample = samples.find(n => n.identifier === 'aw.' + app[0] + '.test')
    assert(sample, 'missing labelled sample for ' + app[1])
    checkBanner(sample, app)
    assert(sample.trigger instanceof Date && sample.trigger > Date.now())
    assert(!JSON.stringify(sample).includes('Example'), 'never replay private previews in samples')
  }
  assert.equal(receipts().length, count, 'sample alerts never create receipts')
  return samples
}

async function test() {
  await manual(-1)
  await receiveAll()
  assert.equal(receipts().length, 4)
  assert.equal(attempts, 0, 'no alerts before opt-in')

  // The existing iPhone has a Telegram marker from the previous version.
  files.set(trialFlag, String(Date.now() - 1000))
  await receiveAll()
  assert.equal(attempts, 1, 'existing Telegram users retain their original scope')
  checkLive(scheduled[0], telegram)
  await checkSamples(2, [telegram])
  await manual(1)
  assert(Number(files.get(fourFlag)) > 0)
  assert.equal(attempts, 2, 'enabling the other apps must not replay existing receipts')

  const start = scheduled.length
  await receiveAll()
  const live = scheduled.slice(start)
  assert.equal(live.length, 4)
  for (const app of apps) checkLive(live.find(n => n.threadIdentifier === 'aw.' + app[0]), app)
  const samples = await checkSamples(1, apps)
  const afterSamples = attempts

  for (const [, label, id] of apps) {
    for (const legacy of [label, id, id + '|AW2|', id + '|AW2|title|AW2|subtitle']) await incoming(legacy)
    const before = receipts()
    await incoming(fields(label))
    assert.equal(JSON.parse(files.get(issue)).code,'name')
    await incoming(fields(id + '.fake'))
    assert.equal(JSON.parse(files.get(issue)).code,'source')
    assert.deepEqual(receipts(),before)
  }
  for (const id of ['com.openai.chat', 'com.apple.mobilecal']) await incoming(fields(id))
  const beforeSkip = receipts()
  for (const [bad,code] of [
    [null,'empty'], [fields(''),'empty'], [fields('dk.simonbs.Scriptable'),'source'],
    [fields('com.google.Gmail'),'source'], [fields('net.whatsapp.WhatsAppSMB'),'source'],
    [[fields(telegram[2]),fields(apps[0][2])],'format'],
    [{app:'Messages',body:'Example'},'format'],
    [{bundleIdentifier:apps[3][2],'Bundle Identifier':telegram[2]},'format'],
    [{bundleIdentifier:apps[0][2],body:{text:'Example'}},'format'],
    [['Mail'],'name'], ['Example|AW2|'+fields(telegram[2]),'source']
  ]) {
    await incoming(bad)
    const note=JSON.parse(files.get(issue))
    assert.deepEqual(Object.keys(note).sort(),['code','time'])
    assert.equal(note.code,code)
    assert.equal(typeof note.time,'number')
  }
  assert.deepEqual(receipts(),beforeSkip)
  await manual(0)
  assert.match(prompts.at(-1), /Unrecognised app identifier/)
  files.set(issue,JSON.stringify({time:Date.now()-8*86400000,code:'source'}))
  await manual(0)
  assert(!files.has(issue))
  assert.equal(attempts, afterSamples, 'only complete previews from the four sources can alert')

  delivered.push(...[...samples, ...live, {identifier:'unrelated', body:'Example Other'}]
    .map(n => ({...n, deliveryDate:new Date()})))
  const before = prompts.length
  await manual(0)
  assert(inspections > 0)
  assert(prompts.length > before + 1)
  const status = () => prompts.at(-1).split('\n').map(s => s.trim().replace(/\s+/g,' '))
  for (const [, label] of apps) {
    const line = status().find(s => s.startsWith(label + ' '))
    assert.match(line, / \d+ \/ 1 \/ 1 ✓$/, 'each app has one exact live alert and one separate test')
  }
  // Cleared alerts, mismatched text, unrelated headings, and old samples must
  // not count as verified previews or as current test deliveries.
  delivered.find(n => n.identifier === 'aw.mail.test').deliveryDate = new Date(0)
  delivered.find(n => n.threadIdentifier === 'aw.whatsapp' && !n.trigger).body = 'Example mismatch'
  delivered.find(n => n.threadIdentifier === 'aw.messages' && !n.trigger).title = 'Unrelated'
  delivered.splice(delivered.findIndex(n => n.threadIdentifier === 'aw.telegram' && !n.trigger), 1)
  await manual(0)
  const report = status().join('\n')
  assert.match(report, /WhatsApp \d+ \/ 1 \/ 0 ✓/)
  assert.match(report, /Telegram \d+ \/ 0 \/ 0 ✓/)
  assert.match(report, /Messages \d+ \/ 0 \/ 0 ✓/)
  assert.match(report, /Mail \d+ \/ 1 \/ 1 –/)
  assert(!prompts.join(' ').includes('Example'), 'diagnostics must be content-free')

  const count = receipts().length
  const removedBefore = removed.length
  await manual(5)
  assert.equal(removed.length-removedBefore,8)
  assert.deepEqual(new Set(removed),new Set(samples.map(n=>n.identifier)))
  assert(!files.has(root+'last-banner-test-v1'))
  assert.equal(receipts().length,count)
  assert(files.has(fourFlag))
  deny = true
  await receiveAll()
  deny = false
  assert.equal(JSON.parse(files.get(issue)).code,'delivery')
  assert.equal(attempts, afterSamples + 4)
  assert.equal(scheduled.length, afterSamples)
  assert(!warnings.join(' ').includes('Example'))
  assert.equal(receipts().length, count + 4, 'failed scheduling must preserve receipts')
  await manual(2)
  assert(!files.has(fourFlag))
  assert(!files.has(issue))
  await receiveAll()
  assert.equal(scheduled.length, afterSamples + 1)
  checkLive(scheduled.at(-1), telegram)

  await manual(3)
  assert(!files.has(trialFlag))
  const stopped = attempts
  await receiveAll()
  assert.equal(attempts, stopped, 'stopping Telegram silences future alerts')
  await manual(0)
  assert(Number(files.get(fourFlag)) > 0, 'fresh opt-in works without a Telegram flag')
  assert.equal(attempts, stopped)
  await receiveAll()
  assert.equal(attempts, stopped + 4)
  await manual(3)
  await receiveAll()
  assert.equal(attempts, stopped + 4, 'stopping all alerts must also silence Telegram')
  assert.equal(receipts().length, count + 20)
  assert.deepEqual(new Set(removed), new Set(samples.map(n => n.identifier)), 'remove only A-Worthy test alerts')
  await manual(0)
  for (const app of apps) {
    const id = app[2], title = 'Example Sender', subtitle = 'Example Group', body = 'Example body |AW2| 🎨'
    for (const payload of [
      [fields(id)], [id,title,subtitle,body],
      {bundleIdentifier:id,title,subtitle,body},
      {'Bundle Identifier':id,Title:title,Subtitle:subtitle,Body:body},
      fields('\u200e'+id+'\u200f')
    ]) {
      const first=scheduled.length
      await incoming(payload)
      assert.equal(scheduled.length,first+1)
      checkLive(scheduled.at(-1),app)
    }
  }
  assert(!files.has(issue))
  console.log('PASS · Wrapped and structured inputs for four apps, missing and conflicting IDs, content-free diagnostics, expiry, recovery.')
  console.log('PASS · Four-app opt-in, legacy Telegram, source isolation, silent alerts, matching receipts, sample isolation, privacy, failure recovery, revert and stop.')
}

async function testEight() {
  files.clear()
  for (const list of [scheduled, prompts, delivered, warnings, removed]) list.length=0
  attempts=0
  const send = sources => Promise.all(sources.map(([, , id]) => incoming(fields(id))))
  const chat = extras[0][2]
  files.set(fourFlag,String(Date.now()-60000))
  await incoming(chat)
  assert.equal(receipts().length,1, 'legacy ChatGPT automation still records its metadata')
  await send(extras)
  assert.equal(attempts,0)
  assert(receipts().every(k=>files.get(k)==='1'), 'no new preview text until this iPhone opts in')
  const original = receipts().length
  await manual(4)
  assert(Number(files.get(eightFlag))>0)
  assert(files.has(fourFlag))
  assert.equal(attempts,0, 'upgrading never replays old receipts')
  assert.equal(receipts().length,original)
  await Promise.all([incoming(chat),send(allApps)])
  await incoming(chat)
  assert.equal(attempts,8)
  assert.equal(receipts().length,original+8, 'ignore ChatGPT metadata before and after the preview')
  const live = scheduled.slice()
  for (const app of allApps) checkLive(live.find(n => n.threadIdentifier==='aw.'+app[0]),app)
  const beforeUnknown = receipts()
  for (const [,name,id] of extras) {
    await incoming(fields(name))
    await incoming(fields(id+'.fake'))
  }
  await incoming(fields('com.facebook.Messenger'))
  assert.deepEqual(receipts(),beforeUnknown)
  await incoming(fields('com.apple.mobilecal'))
  assert.equal(files.get(receipts().at(-1)),'1', 'Calendar remains metadata only')
  assert.equal(attempts,8)
  const samples = await checkSamples(1,allApps)
  delivered.push(...[...live,...samples].map(n=>({...n,deliveryDate:new Date()})))
  await manual(0)
  const status=prompts.at(-1).split('\n').map(s=>s.trim().replace(/\s+/g,' '))
  for (const [,name] of allApps)
    assert.match(status.find(line=>line.startsWith(name+' ')),/ \d+ \/ 1 \/ 1 ✓$/,name+' live preview and separate test delivery')
  assert(!prompts.join(' ').includes('Example'))
  assert(!prompts.at(-1).includes('Calendar'))
  const firstRemoval=removed.length
  await manual(4)
  const cleared = removed.slice(firstRemoval)
  assert.equal(cleared.length,16, 'clear pending and delivered samples only')
  assert.deepEqual(new Set(cleared),new Set(samples.map(n=>n.identifier)))
  assert(files.has(eightFlag))
  assert(!files.has(root+'last-banner-test-v1'))
  await manual(2)
  assert(files.has(fourFlag))
  assert(!files.has(eightFlag))
  const reverted = receipts().length
  const before = scheduled.length
  await send(extras)
  assert.equal(scheduled.length,before)
  assert(receipts().slice(reverted).every(k=>files.get(k)==='1'), 'reverting prevents further preview capture for additional apps')
  await receiveAll()
  assert.equal(scheduled.length,before+4)
  await manual(4)
  assert(files.has(eightFlag))
  await manual(3)
  assert(!files.has(fourFlag) && !files.has(eightFlag) && !files.has(trialFlag))
  await send(allApps)
  assert.equal(scheduled.length,before+4, 'stop silences all eight sources')
  console.log('PASS · Eight-app opt-in, source isolation, stable IDs, ChatGPT deduplication, separate tests, delivery reports, revert and stop.')
}
test().then(testEight).catch(error => { console.error(error); process.exitCode = 1 })
