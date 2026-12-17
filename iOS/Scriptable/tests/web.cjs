// Optional browser integration check using only synthetic alerts.
const assert = require('node:assert/strict')
const {resolve} = require('node:path')
const {chromium} = require('playwright')
const executablePath = process.env.CHROMIUM_PATH
const fs = require('node:fs')
const {script} = JSON.parse(fs.readFileSync(resolve(__dirname,'../build/A-Worthy Inbox.scriptable'),'utf8'))
const template = JSON.parse(script.match(/const html = (.+)/)[1])
const request = script.match(/const incoming = w.evaluateJavaScript\('([^']+)'/)[1]
async function main(){
 const browser = await chromium.launch({executablePath,headless:true})
 try{
  const page = await browser.newPage({viewport:{width:420,height:852},isMobile:true,hasTouch:true,offline:true})
  const errors=[]
  page.on('pageerror',err=>errors.push(err.message))
  const waitNext=()=>page.evaluate(req=>new Promise(resolve=>{window.completion=resolve;window.eval(req)}),request)
  const tap=act=>page.locator('[data-act='+act+']').first().tap({timeout:2000})
  await page.setContent(template.replace('__LIVE_BOOT__', '{"items":[]}'))
  await page.evaluate(()=>document.fonts.ready)
  assert(await page.getByText('No alerts yet').count())
  await tap('refresh')
  assert.deepEqual(await waitNext(),{type:'refresh'})
  await page.evaluate(()=>window.awRefresh({items:Array.from({length:7},(_,i)=>({
    id:'sample'+i,t:Date.now()-60000*i,app:'telegram'
  }))}))
  assert.equal(await page.locator('article').count(),7)
  const promis=waitNext()
  await tap('save')
  const state=await promis
  assert.equal(state.type,'state')
  assert.equal(state.saved.length,1)
  await tap('expand');await tap('open')
  assert.equal((await waitNext()).read.length,1)
  assert.equal((await waitNext()).type,'open')
  await tap('refresh')
  assert.equal((await waitNext()).type,'refresh')
  const added=['facebook','instagram','chatgpt','claude']
  const previews=['whatsapp','telegram','messages','mail',...added]
  const rows=[...previews,'calendar'].map((app,i)=>({app,id:'example'+i,t:Date.now()-60000*i,title:'Sample '+i,subtitle:'Subject',body:'Example text '+i+' <img src=x onerror=alert(1)> '+ '🌤'.repeat(50)}))
  await page.evaluate(items=>window.awRefresh({items,theme:'light',group:'date'}),rows)
  assert.deepEqual(await page.evaluate(()=>Array.from(document.querySelectorAll('article')).filter(n=>n.querySelector('.summary')?.textContent.includes("Example text")).map(n=>n.querySelector('.meta strong').textContent.toLowerCase()).sort()),[...previews].sort())
  assert.equal(await page.locator('article img.art').count(),9)
  await page.locator('article img.art').evaluateAll(images=>Promise.all(images.map(img=>img.decode())))
  assert.equal(await page.locator('.summary img').count(),0)
  for(const width of [320,390,420]){
    await page.setViewportSize({width,height:852})
    assert(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth))
    assert(await page.evaluate(()=>[...document.querySelectorAll('.summary')].every(el=>el.getBoundingClientRect().height>0)))
  }
  await tap('expand')
  assert(await page.locator('.expanded .summary').first().isVisible())
  await tap('theme')
  assert.equal(await page.evaluate(()=>document.documentElement.dataset.theme),'dark')
  assert.equal((await waitNext()).theme,'dark')
  await tap('save')
  const msg=JSON.stringify(await waitNext())
  assert(!msg.includes('Example text')&&!msg.includes('Sample'))
  for (const app of added) {
    const one=rows.find(row=>row.app===app)
    await page.evaluate(item=>window.awRefresh({items:[item],theme:'dark',group:'app'}),one)
    await tap('expand')
    assert.equal((await page.locator('.expanded [data-act=open]').innerText()).trim().toLowerCase(),'open '+app)
    await tap('open')
    assert.deepEqual((await waitNext()).read,[one.id])
    assert.deepEqual(await waitNext(),{type:'open',app})
  }
  assert.deepEqual(errors,[])
  console.log('Passed preview checks for all eight apps, no Calendar text, app art, open actions, escaped markup, three widths and dark mode.')
  console.log('WebView simulation passed. Offline rendering, refresh, bookmarks and read-before-open queue verified.')
 }finally{await browser.close()}
}
main().catch(err=>{console.error(err);process.exitCode=1})
