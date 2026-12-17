const fs=require('fs'),assert=require('assert/strict')
const path=require('node:path')
const src=JSON.parse(fs.readFileSync(path.join(__dirname,'../build/A-Worthy Inbox.scriptable'),'utf8')).script
const make=src.slice(src.indexOf('function makeWidget'),src.indexOf('function encodeView'))
const art=[]
class Stack{
  constructor(){this.labels=[]}
  addImage(im){art.push(im);return {applyFittingContentMode(){},centerAlignImage(){}}}
  addText(s){this.labels.push(s);return {centerAlignText(){}}}
  addStack(){return this}
  addSpacer(){}
  centerAlignContent(){}
  layoutVertically(){}
}
class Color{static white(){return '#fff'}}
class Size{}
for(const widgetFamily of ['small','medium','accessoryInline','accessoryRectangular','accessoryCircular']){
 const create=new Function('config','ListWidget','Data','Image','Color','Size','Font','LinearGradient','source',make+'; return makeWidget')({widgetFamily},Stack,{fromBase64String:s=>Buffer.from(s,'base64')},{fromData:b=>b},Color,Size,{boldRoundedSystemFont:n=>n},class{},k=>[k,'Mail'])
 const widget=create({items:[{app:'mail',read:false},{app:'messages',read:true}]})
 assert.equal(widget.url,'scriptable:///run?scriptName=A-Worthy%20Inbox')
 assert(widget.labels.some(l=>l.includes('1')))
 assert(widget.refreshAfterDate>Date.now())
}
assert.equal(art.length,4)
assert(art.every(b=>b.equals(fs.readFileSync(path.join(__dirname,'../../NativeInbox/Widget/Assets.xcassets/bell.imageset/bell@3x.png')))))
console.log('PASS · five widget formats, approved bell asset, launch URL, unread count and refresh request (API simulation)')
