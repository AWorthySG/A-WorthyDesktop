function readState(withText=true) {
  let flags = {}
  if (fm.fileExists(preferences)) flags = JSON.parse(fm.readString(preferences))
  const items = entries(withText).map(n=>Object.assign(n,{
    read:!!(flags[n.id]&1),saved:!!(flags[n.id]&2)
  }))
  const boot = {items,theme:flags.theme==='dark'?'dark':'light',group:flags.group==='app'?'app':'date'}
  return boot
}
function makeSession(view) {
  // Never dismiss a newer record which arrived after the view was loaded.
  const active = new Set(view.items.map(n=>n.id))
  const undone = new Set()
  return function persist(m) {
    if (!Array.isArray(m.ids)||!Array.isArray(m.read)||!Array.isArray(m.saved)) return
    const ids = new Set(m.ids), read = new Set(m.read), saved = new Set(m.saved)
    const flags = {theme:m.theme==='dark'?'dark':'light',group:m.group==='app'?'app':'date'}
    for (const n of view.items) {
      const p=pathFor(n.id+'.aw')
      if (n.t<=Date.now()-lifetime) continue
      if (!ids.has(n.id)) {
        if (active.has(n.id)&&fm.fileExists(p)) {
          fm.remove(p)
          undone.add(n.id)
          active.delete(n.id)
        }
      } else {
        if (undone.has(n.id)) {
          fm.writeString(p,receipt(n.app,n))
          active.add(n.id)
          undone.delete(n.id)
        }
        const bits = (read.has(n.id)?1:0) | (saved.has(n.id)?2:0)
        if (bits) flags[n.id]=bits
      }
    }
    fm.writeString(preferences,JSON.stringify(flags))
  }
}
function makeWidget(view) {
  const w = new ListWidget()
  w.url = 'scriptable:///run?scriptName=A-Worthy%20Inbox'
  const unseen = view.items.filter(n=>!n.read)
  const count = unseen.length
  const fam = config.widgetFamily || ''
  const lock = fam.startsWith('accessory')
  const small = fam === 'accessoryCircular'
  const inline = fam === 'accessoryInline'
  const ink = lock ? Color.white() : new Color('#203047')
  if (!lock) {
    const g = new LinearGradient()
    g.colors = [new Color('#fff4dc'),new Color('#fdded9'),new Color('#e4defe')]
    g.locations = [0,0.54,1]
    w.backgroundGradient = g
  }
  function line(s,size,parent=w) {
    const label = parent.addText(s)
    label.lineLimit = 1
    label.minimumScaleFactor = 0.65
    label.font = Font.boldRoundedSystemFont(size)
    label.textColor = ink
    if(small) label.centerAlignText()
  }
  if (inline) line('A-Worthy · '+count+' unread',14)
  else {
    const art = Image.fromData(Data.fromBase64String('__BELL_BYTES__'))
    function mascot(parent,px) {
      const img=parent.addImage(art)
      img.imageSize=new Size(px,px)
      img.applyFittingContentMode()
      if (small) img.centerAlignImage()
    }
    w.addSpacer()
    if (small) {
      mascot(w,24)
      line(String(count),17)
    } else {
      const row = w.addStack()
      row.centerAlignContent()
      mascot(row,lock?40:34)
      row.addSpacer(5)
      const txt=row.addStack()
      txt.layoutVertically()
      line('A-Worthy',lock?15:17,txt)
      if(lock) line(count?count+' unread':'All caught up',13,txt)
      else {
        w.addSpacer()
        line(count+' unread',24)
        w.addSpacer()
        const labels=Array.from(new Set(unseen.map(n=>source(n.app)[1])))
        line(labels.slice(0,2).join(' · ') || 'All caught up',12)
      }
    }
    w.addSpacer()
  }
  w.refreshAfterDate=new Date(Date.now()+15*60000)
  return w
}
function encodeView(v) {
  return JSON.stringify(v).replace(/[<>&\u2028\u2029]/g,ch=>'\\u'+ch.charCodeAt(0).toString(16).padStart(4,'0'))
}
async function display() {
  let view = readState()
  let persist = makeSession(view)
  const w = new WebView()
  const html = __EMBED_HTML__
  await w.loadHTML(html.replace('__LIVE_BOOT__',()=>encodeView(view)))
  const closed = w.present(false).then(()=>null)
  // Let iOS attach the sheet before asking WebKit to suspend for input.
  if (typeof Timer !== 'undefined') {
    const ready = await Promise.race([closed,new Promise(resolve=>Timer.schedule(650,false,()=>resolve(true)))])
    if(!ready) return
  }
  while(true) {
    const incoming = w.evaluateJavaScript('(function(){if(window.awQueue.length){completion(window.awQueue.shift())}else{window.awNext=completion}})();',true)
    const m = await Promise.race([closed,incoming])
    if (!m) break
    if (m.type==='state') persist(m)
    if (m.type==='refresh') {
      view = readState()
      persist = makeSession(view)
      await w.evaluateJavaScript('window.awRefresh('+encodeView(view)+');true')
    }
    if (m.type==='open') {
      const a = source(m.app)
      if (!a) continue
      // These two apps have no installed AW launcher. Only open fixed destinations.
      if (a[0]==='facebook') Safari.open('https://www.facebook.com/')
      else if (a[0]==='instagram') Safari.open('https://www.instagram.com/')
      else Safari.open('shortcuts://run-shortcut?name='+encodeURIComponent('AW '+a[1]))
    }
  }
}
if (config.runsInWidget) Script.setWidget(makeWidget(readState(false)))
else await display()
Script.complete()
