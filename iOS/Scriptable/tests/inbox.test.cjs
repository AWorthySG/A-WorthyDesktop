const fs=require('node:fs'),assert=require('node:assert/strict')
const base = require('node:path').join(__dirname,'../build/')
const get=name=>JSON.parse(fs.readFileSync(base+'A-Worthy '+name+'.scriptable','utf8')).script
const local=new Map()
const fm={libraryDirectory:()=>'/Private',joinPath:(r,x)=>r+'/'+x,createDirectory:()=>{},fileExists:p=>local.has(p),listContents:p=>[...local.keys()].filter(x=>x.startsWith(p+'/')).map(x=>x.slice(p.length+1)),remove:p=>local.delete(p),writeString:(k,v)=>{assert(k.startsWith('/Private/AWInbox-v1/'));local.set(k,v)},readString:k=>local.get(k)}
const FileManager={local:()=>fm}
const A=Object.getPrototypeOf(async()=>{}).constructor
const cap=new A('FileManager','config','args','Script','Notification',get('Capture'))
const notifications=[]
class Notification { async schedule(){notifications.push(this)} }
const capture=shortcutParameter=>cap(FileManager,{}, {shortcutParameter}, {complete(){}},Notification)
const launch=new A('FileManager','config','args','Script','WebView','Safari',get('Inbox'))
const widgets=[]
const ios={complete(){},setWidget(w){widgets.push(w)}}
let urls=[],htmls=[],events=[],frames=[]
class WebView{
  async loadHTML(s){htmls.push(s)}
  present(){return new Promise(r=>this.end=r)}
  async evaluateJavaScript(js,cb){
    if(cb){
      if(!events.length){this.end();return null}
      const m=events.shift()
      if(typeof m==='function')return m()
      return m
    }
    if(js.startsWith('window.awRefresh('))frames.push(JSON.parse(js.slice('window.awRefresh('.length,-6)))
  }
}
const run=()=>launch(FileManager,{}, {},ios,WebView,{open:s=>urls.push(s)})
function boot(){return JSON.parse(htmls.at(-1).split('const boot=')[1].split(';\n')[0])}
const state=(ids,read=[],saved=[])=>({type:'state',ids,read,saved,theme:'dark',group:'app'})
;(async()=>{
 await run()
 assert.deepEqual(boot().items,[])
 for(const x of [null, {}, ['Mail'], {app:'WhatsApp',text:'secret'},'WhatsApp\nSecret','com.apple.mobilemail|unknown','secret','<script>','com.apple.bank','WA Business','constructor','type'])await capture(x)
 assert.equal(local.size,0)
 const bundle=['net.whatsapp.WhatsApp','ph.telegra.Telegraph','com.apple.MobileSMS','com.apple.mobilemail','com.openai.chat','com.apple.mobilecal']
 await Promise.all(bundle.map(capture))
 await run()
 assert.equal(boot().items.length,6)
 const ids=boot().items.map(n=>n.id)
 assert.equal(new Set(ids).size,6)
 for (const n of boot().items)assert.deepEqual(Object.keys(n).sort(),['app','id','read','saved','t'])
 events=[async()=>{await capture('Messages');return state(ids.slice(1),[ids[1]],[ids[2]])}, {type:'open',app:'javascript:alert(1)'},{type:'open',app:'whatsapp'},{type:'refresh'}]
 await run()
 assert.deepEqual(urls,['shortcuts://run-shortcut?name=AW%20WhatsApp'])
 assert.equal(frames[0].items.length,6)
 assert(!frames[0].items.some(i=>i.id===ids[0]))
 assert(frames[0].items.find(i=>i.id===ids[1]).read)
 assert(frames[0].items.find(i=>i.id===ids[2]).saved)
 assert.equal(frames[0].theme,'dark')
 assert.equal(frames[0].group,'app')
 const remaining=frames[0].items.map(i=>i.id)
 events=[state([]),state(remaining),{type:'refresh'}]
 await run()
 assert.equal(frames[1].items.length,6)
 const old=String(Date.now()-7*86400000-1000)+'-1-aabbccdd'
 const p='/Private/AWInbox-v1/'
 local.set(p+old+'.aw','1');local.set(p+'view.json',JSON.stringify({[old]:3}))
 local.set(p+'other.txt','not ours')
 await capture('Telegram')
 assert(!local.has(p+old+'.aw'))
 assert.equal(local.get(p+'view.json'),'{}')
 assert.equal(local.get(p+'other.txt'),'not ours')
 await run()
 assert.equal(boot().items.length,7)
 assert(!htmls.at(-1).includes('__LIVE_BOOT__'))
 assert(!/seedRows|localStorage|fetch\(/.test(htmls.at(-1)))
 for(const n of ['Capture','Inbox']) assert(!/new Request|Notification\.removeAll|FileManager\.iCloud/.test(get(n)))
 assert(!/new Notification|Notification\./.test(get('Inbox')))
 console.log('PASS · empty start, rejects unsupported and raw content, six bundle IDs, concurrent arrivals, open allowlist, dismissal and undo, refresh, seven-day expiry, no other files touched.')

 // All notification fields here are synthetic. Never save these fixtures to disk.
 local.clear()
 const preview=(id,title='',subtitle='',body='')=>capture([id,title,subtitle,body].join('|AW2|'))
 const unsafe='</script><script>alert("sample")</script> & |AW2| 📒'
 const sample='📝'.repeat(320)
 await preview('com.example.unknown','Excluded')
 assert.equal(local.size,0)
 await preview(bundle[0],'Sample sender','','Sample message')
 await preview(bundle[1],'Sample group','Sample user',unsafe)
 await preview(bundle[2],'','', 'Body only')
 await preview(bundle[3],sample,sample,sample)
 await capture(bundle[4])
 await preview(bundle[5],'Excluded title','Excluded subject','Excluded body')
 assert(![...local.values()].some(s=>s.includes('Excluded')))
 await run()
 const items=boot().items
 assert.equal(items.length,6)
 const byApp=app=>items.find(n=>n.app===app)
 const fields=n=>[n.title||'',n.subtitle||'',n.body||'']
 assert.deepEqual(fields(byApp('whatsapp')),['Sample sender','','Sample message'])
 const tg=byApp('telegram')
 assert.deepEqual(fields(tg),['Sample group','Sample user',unsafe])
 assert(!htmls.at(-1).includes('</script><script>alert("sample")'))
 assert.deepEqual(fields(byApp('messages')),['','','Body only'])
 assert.deepEqual(fields(byApp('mail')),[96,120,240].map(n=>'📝'.repeat(n-1)+'…'))
 for(const app of ['chatgpt','calendar'])assert.deepEqual(Object.keys(byApp(app)).sort(),['app','id','read','saved','t'])
 const all=items.map(n=>n.id),receipt=p+tg.id+'.aw'
 events=[state(all.filter(id=>id!==tg.id)),()=>{
   assert(!local.has(receipt))
   return state(all,[tg.id],[tg.id])
 },{type:'refresh'}]
 await run()
 assert.deepEqual(frames.at(-1).items.find(n=>n.id===tg.id),{...tg,read:true,saved:true})
 const flags=JSON.parse(local.get(p+'view.json'))
 assert.deepEqual(flags,{theme:'dark',group:'app',[tg.id]:3})
 local.set(p+old+'.aw',local.get(receipt))
 local.delete(receipt)
 local.set(p+'view.json',JSON.stringify({[old]:flags[tg.id]}))
 await run()
 assert(!local.has(p+old+'.aw'))
 assert.equal(local.get(p+'view.json'),'{}')
 assert(!boot().items.some(n=>n.app==='telegram'))
 await preview(bundle[1])
 await run()
 assert.deepEqual(fields(boot().items.find(n=>n.app==='telegram')),['','',''])
 console.log('PASS · four preview sources, two metadata-only sources, empty fields, Unicode limits, safe HTML, dismissal and undo, private flags and seven-day expiry of saved previews.')

 // Test the shipped Capture and Inbox scripts together with synthetic inputs.
 local.clear()
 local.set(p+'four-app-banners-v1',String(Date.now()-60000))
 local.set(p+'eight-app-banners-v1',String(Date.now()-1000))
 const extras=[
   ['chatgpt',bundle[4],4,'shortcuts://run-shortcut?name=AW%20ChatGPT'],
   ['facebook','com.facebook.Facebook',6,'https://www.facebook.com/'],
   ['instagram','com.burbn.instagram',7,'https://www.instagram.com/'],
   ['claude','com.anthropic.claude',8,'shortcuts://run-shortcut?name=AW%20Claude']
 ]
 await capture(bundle[4])
 await Promise.all(extras.map(([key,id])=>preview(id,'Source '+key,'Topic',unsafe)))
 await capture(bundle[4])
 await preview(bundle[5],'Excluded title','Excluded subject','Excluded body')
 assert(![...local.values()].some(s=>s.includes('Excluded')))
 const start=urls.length
 events=extras.map(([app])=>({type:'open',app}))
 await run()
 assert.deepEqual(urls.slice(start),extras.map(row=>row[3]))
 const extended=boot().items
 assert.equal(extended.length,5, 'one receipt per app including Calendar despite legacy ChatGPT inputs')
 assert.equal(notifications.length,4)
 for(const [key,,index] of extras){
   const item=extended.find(n=>n.app===key)
   assert(item,key+' missing from inbox')
   assert.equal(Number(item.id.split('-')[1]),index)
   assert.deepEqual(fields(item),['Source '+key,'Topic',unsafe])
   assert(notifications.some(n=>n.identifier==='aw.'+key+'.'+item.id && n.body===unsafe))
   assert(htmls.at(-1).includes('id="icon-'+key+'"'),key+' icon missing')
 }
 assert(!htmls.at(-1).includes('</script><script>alert("sample")'))
 assert.deepEqual(fields(extended.find(n=>n.app==='calendar')),['','',''])
 const expired=p+String(Date.now()-8*86400000)+'-8-aabbccdd.aw'
 local.set(expired,'1')
 await run()
 assert(!local.has(expired))
 console.log('PASS · Packaged Facebook, Instagram, ChatGPT and Claude notification text, icons, fixed app targets, metadata-only Calendar, duplicate suppression and expiry.')
})().catch(e=>{console.error(e);process.exitCode=1})
