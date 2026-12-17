'use strict'
const fs = require('node:fs')
const path = require('node:path')

const read = file => fs.readFileSync(path.join(__dirname, file), 'utf8')
const bytes = file => fs.readFileSync(path.join(__dirname, file), 'base64')
const font = '../../Assets/Nunito/'
const artwork = '../NativeInbox/Inbox/Resources/NotificationArt/'
const bell = bytes('../NativeInbox/Widget/Assets.xcassets/bell.imageset/bell@3x.png')
const apps = ['whatsapp', 'telegram', 'messages', 'mail', 'chatgpt', 'facebook', 'instagram', 'claude']
const image = (id, png) => '<img alt="" id="' + id + '" src="data:image/png;base64,' + png + '">'
const images = apps.map(key => image('icon-' + key, bytes(artwork + key + '.png')))
images.push(image('bell', bell))
const styles = read('web/style.css').replace('__FONT__', 'data:font/ttf;base64,' + bytes(font + 'Nunito.ttf'))
const web = read('web/view.js')
const html = read('web/index.html')
  .replace('__LICENSE__', () => read(font + 'OFL.txt'))
  .replace('__STYLES__', () => styles)
  .replace('__ART__', () => images.join(''))
  .replace('__SCRIPT__', () => web)
if (html.split('__LIVE_BOOT__').length !== 2) throw new Error('Expected one inbox data placeholder')
new Function(web.replace('__LIVE_BOOT__', '{}'))

const build = path.join(__dirname, 'build')
fs.mkdirSync(build, {recursive:true})
const AsyncFunction = Object.getPrototypeOf(async () => {}).constructor
function pack(name, icon, body) {
  const script = read('storage.js') + '\n' + body
  new AsyncFunction(script)
  const entry = {name, icon, script, always_run_in_app:false, share_sheet_inputs:[]}
  fs.writeFileSync(path.join(build, name + '.scriptable'), JSON.stringify(entry))
}

pack('A-Worthy Capture', {color:'teal', glyph:'inbox'}, read('capture.js'))
pack('A-Worthy Inbox', {color:'orange', glyph:'bell'}, read('inbox.js')
  .replace('__BELL_BYTES__', bell)
  .replace('__EMBED_HTML__', () => JSON.stringify(html)))
