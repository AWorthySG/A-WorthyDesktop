// Receipt indices are permanent. Append new apps, never reorder. No network or contacts.
// Private Scriptable library. Each receipt has a distinct file so simultaneous
// shortcuts cannot overwrite a shared list. Receipt time comes from this phone.
const apps = [
  ['whatsapp', 'WhatsApp', 'net.whatsapp.WhatsApp'],
  ['telegram','Telegram','ph.telegra.Telegraph'],
  ['messages','Messages','com.apple.MobileSMS'],
  ['mail','Mail','com.apple.mobilemail'],
  ['chatgpt','ChatGPT','com.openai.chat'],
  ['calendar','Calendar','com.apple.mobilecal'],
  ['facebook','Facebook','com.facebook.Facebook'],
  ['instagram','Instagram','com.burbn.instagram'],
  ['claude','Claude','com.anthropic.claude']
]
const fm = FileManager.local()
const dir = fm.joinPath(fm.libraryDirectory(),'AWInbox-v1')
if (!fm.fileExists(dir)) fm.createDirectory(dir,true)
const pathFor = name => fm.joinPath(dir,name)
const lifetime = 7 * 86400000
function source(value) {
  if (typeof value !== 'string' || value.length > 64) return null
  const key = value.trim().toLowerCase()
  return apps.find(row=>row.some(s=>s.toLowerCase() === key)) || null
}
const preferences = pathFor('view.json')
const extraSources = new Set(['chatgpt','facebook','instagram','claude'])
const previewSources = new Set(['whatsapp','telegram','messages','mail',...extraSources])
const eightPath = pathFor('eight-app-banners-v1')
const allPath = pathFor('four-app-banners-v1')
const readTime = path => fm.fileExists(path) ? Number(fm.readString(path)) || 0 : 0
const extraSince = () => readTime(allPath) && readTime(eightPath)
const separator = '|AW2|'
function previewFor(app, fields) {
  const result = {}
  if (!previewSources.has(app) || !fields || typeof fields !== 'object') return result
  for (const [key,limit] of [['title',96],['subtitle',120],['body',240]]) {
    const value = fields[key]
    if (typeof value !== 'string') continue
    const clean = value.replace(/[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/g,' ').replace(/\s+/g,' ').trim()
    if (!clean) continue
    const chars = Array.from(clean)
    result[key] = chars.length > limit ? chars.slice(0,limit-1).join('')+'…' : clean
  }
  return result
}
function receipt(app,fields) {
  const preview = previewFor(app, fields)
  return Object.keys(preview).length ? JSON.stringify(preview) : '1'
}
function entries(withText=false) {
  const cutoff = Date.now() - lifetime
  const list = []
  for (const f of fm.listContents(dir)) {
    const m = /^(\d{13})-([0-8])-([a-z0-9]{8})\.aw$/.exec(f)
    if (!m) continue
    if (+m[1] <= cutoff) {
      try { fm.remove(pathFor(f)) } catch (_) {}
    } else {
      const item = {id:f.slice(0,-3),t:+m[1],app:apps[+m[2]][0]}
      if (withText && previewSources.has(item.app)) {
        try {
          const raw = fm.readString(pathFor(f))
          if (raw && raw !== '1') Object.assign(item,previewFor(item.app,JSON.parse(raw)))
        } catch (_) {} // A missing or damaged preview still leaves a usable app alert.
      }
      list.push(item)
    }
  }
  // Remove expired read/save markers on the next run, even in the background.
  if (fm.fileExists(preferences)) {
    let flags
    try { flags=JSON.parse(fm.readString(preferences)) } catch (_) {}
    if (!flags || typeof flags!=='object') return list.sort((a,b)=>b.t-a.t)
    let changed=false
    for (const id of Object.keys(flags)) {
      if (/^\d{13}-/.test(id) && Number(id.slice(0,13))<=cutoff) {
        delete flags[id]
        changed=true
      }
    }
    if(changed) fm.writeString(preferences,JSON.stringify(flags))
  }
  return list.sort((a,b)=>b.t-a.t)
}
// Shortcuts can return Text, a single item, a list or a dictionary. Never
// search titles, bodies or an arbitrary object's description for an app name.
function unpack(input) {
  const plain = typeof input === 'string'
  if (Array.isArray(input) && input.length === 1) input = input[0]
  if (input == null) return {error:'empty'}
  let fields
  if (typeof input === 'string') {
    const [id,title,subtitle,...body] = input.split(separator)
    fields = [id]
    if (title !== undefined) fields.push(title)
    if (subtitle !== undefined) fields.push(subtitle)
    if (body.length) fields.push(body.join(separator))
  } else if (Array.isArray(input)) {
    if (input.length !== 4) return {error:'format'}
    fields = input
  } else if (typeof input === 'object') {
    const keys = ['bundleIdentifier','Bundle Identifier']
    const ids = keys.filter(k=>Object.prototype.hasOwnProperty.call(input,k))
    if (ids.length !== 1) return {error:'format'}
    fields = [input[ids[0]], input.title ?? input.Title,
      input.subtitle ?? input.Subtitle, input.body ?? input.Body]
    if (fields.slice(1).every(v=>v==null)) fields.length = 1
  } else return {error:'format'}
  if (fields.some(v=>v != null && typeof v !== 'string')) return {error:'format'}
  // Strip invisible directional marks only at the boundary of the ID.
  const id = (fields[0] || '').replace(/^[\s\u200b\u200e\u200f\u202a-\u202e\u2066-\u2069]+|[\s\u200b\u200e\u200f\u202a-\u202e\u2066-\u2069]+$/g,'')
  if (!id) return {error:'empty'}
  const app = source(id)
  if (!app) return {error:'source'}
  // A legacy name alone is metadata only. Structured input must carry a bundle ID.
  if ((fields.length>1 || !plain) && id.toLowerCase() !== app[2].toLowerCase())
    return {error:'name'}
  const [,title,subtitle,body] = fields
  return {app,fullInput:fields.length===4,preview:{title,subtitle,body}}
}
function capture(input, skipped) {
  const packet = unpack(input)
  if (packet.error) {
    if (skipped) skipped(packet.error)
    return false
  }
  const a = packet.app
  // The old Calendar/ChatGPT shortcut can also run during migration.
  // Only the preview automation has all four fields. Don't double-count it.
  if (extraSources.has(a[0])) {
    if (extraSince()) {
      if (!packet.fullInput) return false
    } else if (packet.fullInput || Object.values(packet.preview).some(v=>v!=null)) {
      return false
    }
  }
  const key = Date.now()+'-'+apps.indexOf(a)+'-'+Math.random().toString(36).slice(2,10).padEnd(8,'0')
  const raw = receipt(a[0],packet.preview)
  fm.writeString(pathFor(key+'.aw'),raw)
  entries()
  return {id:key, app:a[0], fullInput:packet.fullInput, preview:raw==='1'?{}:JSON.parse(raw)}
}
