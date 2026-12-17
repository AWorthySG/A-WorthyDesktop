'use strict';
const boot=__LIVE_BOOT__;
const $=s=>document.querySelector(s);
const $$=s=>[...document.querySelectorAll(s)];
const paths={
  moon:'M20.9 14.5A9.2 9.2 0 0 1 9.5 3.1a9.2 9.2 0 1 0 11.4 11.4z M17.3 3.3v5.4m-2.7-2.7H20',
  sun:'M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0 M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.3 1.3m11.4 11.4L19 19M5 19l1.3-1.3M17.7 6.3L19 5',
  down:'M6 9l6 6 6-6',right:'M9 6l6 6-6 6',up:'M6 15l6-6 6 6',
  reset:'M3 5v6h6 M3 11a9 9 0 1 1 1.9 7',
  search:'M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 1 1 15 0 M16 16l5 5',
  double:'M2 12l5 5 10-11M12 15.5l2 2 8-9',
  save:'M7 3h10q2 0 2 2v16l-7-4.7L5 21V5q0-2 2-2z',
  sort:'M3 6h12M3 11h8M3 16h5M17 10v11m-4-4 4 4 4-4',
  grid:'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z',
  check:'M4 12l5 5L20 6',x:'M6 6l12 12M18 6L6 18',
  open:'M7 17L19 5M8 5h11v11',
  clock:'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0M12 7v5l3 2',
  mail:'M4 5h16q2 0 2 2v10q0 2-2 2H4q-2 0-2-2V7q0-2 2-2z M3 7l9 6 9-6'
};
const svg=key=>'<svg class="ic" viewBox="0 0 24 24" aria-hidden="true"><path d="'+paths[key]+'"/></svg>';
$$('[data-icon]').forEach(el=>el.outerHTML=svg(el.dataset.icon));
const apps={
  whatsapp:['WhatsApp','#d7f5e4','#e9fbef','#ade4c8','#168757','#1b413c'],
  telegram:['Telegram','#d6edff','#ebf6ff','#b2d8f6','#2278c6','#1e3b5e'],
  messages:['Messages','#eadfff','#f4efff','#d5bef9','#8a55d3','#403360'],
  mail:['Mail','#ffe3d3','#fff1e6','#f9c8ac','#d96336','#54363a'],
  chatgpt:['ChatGPT','#d0f4ee','#e5fcf8','#9fdfd5','#11847a','#184747'],
  calendar:['Calendar','#ffefc1','#fff8dc','#f3d68e','#b57609','#50412f'],
  facebook:['Facebook','#dbe7ff','#eef4ff','#b9ceff','#2367d0','#183d73'],
  instagram:['Instagram','#ffe3ec','#f6e7ff','#eebad5','#b63676','#623651'],
  claude:['Claude','#ffebd3','#fff6eb','#f2c39c','#ba502c','#663c32']
};

(function live(boot) {
  window.awQueue = [];
  window.awSend = m => {
    if (window.awNext) {
      const f = window.awNext;
      window.awNext = null;
      f(m);
    } else window.awQueue.push(m);
  };
  const feed=$('#feed'), cards=$('#cards'), input=$('#query'), overlay=$('#overlay'), sheet=$('#sheet'), toast=$('#toast');
  const state={tab:'all', expanded:null, group:'date',theme:'light',items:[]};
  const appName=k=>apps[k][0];
  const previewApps=new Set(['whatsapp','telegram','messages','mail','facebook','instagram','chatgpt','claude']);
  const previewFields=['title','subtitle','body'];
  const hour=new Intl.DateTimeFormat('en-US',{hour:'numeric',minute:'2-digit',hour12:true});
  const shortDay=new Intl.DateTimeFormat('en-GB',{month:'short',day:'numeric'});
  const fullDay=new Intl.DateTimeFormat('en-GB',{month:'short',day:'numeric',year:'numeric'});
  let today, yesterday, now;
  function dateLabel(t){
    const d=new Date(t), day=d.toDateString();
    if(day===today)return 'Today';
    if(day===yesterday)return 'Yesterday';
    return (d.getFullYear()===now.getFullYear()?shortDay:fullDay).format(d);
  }
  function formatTime(t){
    return hour.format(t).replace(/\s+([AP])M/i,' $1M').toLowerCase();
  }
  function elapsed(t){
    const mins=Math.floor((Date.now()-t)/60000);
    if(mins<0||new Date(t).toDateString()!==today)return '';
    return mins===0?'now':mins<60?mins+'m ago':Math.floor(mins/60)+'h ago';
  }
  function persist(){
    const {items,group,theme}=state;
    window.awSend({type:'state',ids:items.map(n=>n.id),read:items.filter(n=>n.read).map(n=>n.id),
      saved:items.filter(n=>n.saved).map(n=>n.id),group,theme});
  }
  function theme(){
    const dark=state.theme==='dark', b=$('[data-act=theme]');
    document.documentElement.dataset.theme=state.theme;
    b.setAttribute('aria-label',dark?'Use light mode':'Use dark mode');
    b.innerHTML=svg(dark?'sun':'moon');
    $('meta[name=theme-color]').content=dark?'#26283d':'#fff5e8';
  }
  // Alert text belongs only in text nodes, never in attributes or the bridge.
  function summary(n){
    if(!n.title&&!n.subtitle&&!n.body)return '';
    const text=s=>'<bdi>'+s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;')+'</bdi>';
    const sender=n.title?'<b>'+text(n.title)+(n.subtitle||n.body?': ':'')+'</b>':'';
    const subject=n.subtitle?'<span class="subject">'+text(n.subtitle)+'</span>':'';
    const divider=n.subtitle&&n.body?'<span class="divider"> — </span>':'';
    return '<span class="summary">'+sender+subject+divider+(n.body?text(n.body):'')+'</span>';
  }
  function card(n){
    const open=n.id===state.expanded, [name,from,to,border,dot,deep]=apps[n.app];
    const when=(state.group==='app'?dateLabel(n.t)+' · ':'')+formatTime(n.t);
    const snippet=summary(n);
    return `<article class="card${open?' expanded':''}" data-id="${n.id}" style="--from:${from};--to:${to};--border:${border};--dot:${dot};--deep:${deep}">
      <div class="erase"><button data-act="dismiss">${svg('x')}Dismiss</button></div>
      <div class="surface">
        <button class="card-main${snippet?' with-preview':''}" data-act="expand" aria-expanded="${open}">
          <span data-art="${n.app}"></span>
          <span class="copy">
            <span class="meta"><strong>${name}</strong>${n.read?'':'<span class="dot" role="img" aria-label="Unread"></span>'}
              <span class="ago" data-ts="${n.t}">${elapsed(n.t)}</span>
            </span>
            ${snippet}<time datetime="${new Date(n.t).toISOString()}">${when}</time>
          </span>
        </button>
        <button data-act="save" class="pin" aria-label="${n.saved?'Remove bookmark':'Save notification'}" aria-pressed="${n.saved}">${svg('save')}</button>
        ${open?`<div class="actions"><button data-act="open">${svg('open')} Open ${name}</button><button data-act="mark">${svg(n.read?'mail':'check')} ${n.read?'Mark unread':'Mark read'}</button><button data-act="dismiss" aria-label="Dismiss notification">${svg('x')}</button></div>`:''}
      </div>
    </article>`;
  }
  function render(top=false){
    const y=top?0:feed.scrollTop, query=input.value.trim().toLowerCase();
    now=new Date();today=now.toDateString();
    const prev=new Date(now);prev.setDate(prev.getDate()-1);yesterday=prev.toDateString();
    const groups=new Map();
    let unread=0;
    for(const n of state.items){
      if(!n.read)unread++;
      if((state.tab==='unread'&&n.read)||(state.tab==='saved'&&!n.saved))continue;
      if(query&&!appName(n.app).toLowerCase().includes(query)&&!previewFields.some(k=>n[k]?.toLowerCase().includes(query)))continue;
      const label=state.group==='app'?appName(n.app):dateLabel(n.t);
      if(!groups.has(label))groups.set(label,[]);
      groups.get(label).push(n);
    }
    $('#unread').textContent=unread;
    $('[data-act=readAll]').disabled=!unread;
    $$('[data-tab]').forEach(b=>b.setAttribute('aria-pressed',b.dataset.tab===state.tab));
    $('#orderLabel').textContent=state.group==='date'?'By date':'By app';
    $('#sectionTitle').textContent=groups.keys().next().value||(query?'Search':state.tab==='saved'?'Saved':state.tab==='unread'?'Unread':'Inbox');
    if(groups.size){
      cards.innerHTML=[...groups].map(([label,items],idx)=>(idx?'<div class="subgroup"><h3>'+label+'</h3><span>'+items.length+'</span></div>':'')+items.map(card).join('')).join('');
      for(const el of cards.querySelectorAll('[data-art]')){
        const img=(document.getElementById('icon-'+el.dataset.art) || $('#bell')).cloneNode();
        img.removeAttribute('id');img.className='art';el.replaceWith(img);
      }
    } else {
      const [title,desc,act,label]=query?['No matches','Try another app, name or phrase.','clearQuery','Clear search']:
        state.tab==='saved'?['No saved notifications','Tap the bookmark on an alert to keep it here.','all','View all']:
        state.tab==='unread'?['All caught up','You have no unread alerts.','all','View all']:
        ['No alerts yet','New alerts appear here with a preview when available.','refresh','Refresh'];
      cards.innerHTML='<div class="empty"><h3>'+title+'</h3><p>'+desc+'</p><button data-act="'+act+'">'+label+'</button></div>';
      const bell=$('#bell').cloneNode();bell.removeAttribute('id');$('.empty').prepend(bell);
    }
    feed.scrollTop=y;
  }
  function update(top=false){render(top);persist()}
  let undo=null,timer,refreshTimer;
  function hideToast(){clearTimeout(timer);toast.hidden=true;undo=null;toast.replaceChildren()}
  function notify(text,fn=null){
    hideToast();undo=fn;
    toast.innerHTML=svg('check')+'<span>'+text+'</span>'+(fn?'<button data-act="undo">Undo</button>':'');
    toast.hidden=false;timer=setTimeout(hideToast,fn?6800:2200);
  }
  function remove(n){
    const y=feed.scrollTop, index=state.items.indexOf(n);
    state.items.splice(index,1);state.expanded=null;update();
    notify('Notification dismissed',()=>{state.items.splice(index,0,n);update();feed.scrollTop=y});
  }
  function search(show){
    $('.find').hidden=!show;$('.titleline').hidden=show;
    if(show)input.focus();else{input.value='';state.expanded=null;render(true)}
  }
  input.addEventListener('input',()=>{state.expanded=null;render(true)});
  const groupButton=$('[data-act=group]');
  function chooseGroup(){
    groupButton.setAttribute('aria-expanded','true');
    sheet.innerHTML='<div class="titleline"><h2 id="sheetTitle">Group notifications</h2><button data-act="close" class="round iconbtn" aria-label="Close">'+svg('x')+'</button></div>'+
      ['date','app'].map(g=>'<button data-group="'+g+'" class="row">'+svg(g==='date'?'clock':'grid')+(g==='date'?'By date':'By app')+(g===state.group?svg('check'):'')+'</button>').join('');
    overlay.hidden=false;$('#inbox').inert=true;sheet.querySelector('button').focus({preventScroll:true});
  }
  function closeGroup(){
    overlay.hidden=true;$('#inbox').inert=false;groupButton.setAttribute('aria-expanded','false');
    groupButton.focus({preventScroll:true});sheet.replaceChildren();
  }
  document.addEventListener('click',e=>{
    if(e.target===overlay){closeGroup();return}
    const b=e.target.closest('button');if(!b)return;
    const {act,tab,group}=b.dataset;
    const article=b.closest('.card'), n=article&&state.items.find(n=>n.id===article.dataset.id);
    if(article?.classList.contains('revealed')&&act!=='dismiss'){article.classList.remove('revealed');return}
    if(act!=='undo')hideToast();
    if(tab){state.tab=tab;state.expanded=null;render(true);return}
    if(group){state.group=group;closeGroup();state.expanded=null;update(true);return}
    switch(act){
      case 'theme':state.theme=state.theme==='dark'?'light':'dark';theme();persist();break;
      case 'search':search(true);break;
      case 'closeSearch':search(false);break;
      case 'clearQuery':input.value='';input.focus();render(true);break;
      case 'all':state.tab='all';render(true);break;
      case 'expand':{
        state.expanded=state.expanded===n.id?null:n.id;render();
        if(state.expanded){
          const box=$('.expanded').getBoundingClientRect(), view=feed.getBoundingClientRect();
          if(box.height>view.height-22)feed.scrollTop+=box.top-view.top-5;
          else if(box.bottom>view.bottom-22)feed.scrollTop+=box.bottom-view.bottom+22;
          else if(box.top<view.top)feed.scrollTop+=box.top-view.top-5;
        }
        break;
      }
      case 'save':n.saved=!n.saved;update();if(!n.saved&&state.tab==='saved')notify('Removed from Saved',()=>{n.saved=true;update()});break;
      case 'dismiss':remove(n);break;
      case 'mark':n.read=!n.read;state.expanded=null;update();notify(n.read?'Marked as read':'Marked as unread',()=>{n.read=!n.read;update()});break;
      case 'readAll':{
        const unread=state.items.filter(n=>!n.read);
        unread.forEach(n=>n.read=true);state.expanded=null;update();
        notify('All marked as read',()=>{unread.forEach(n=>n.read=false);update()});break;
      }
      case 'undo':{const fn=undo;hideToast();fn?.();break}
      case 'group':chooseGroup();break;
      case 'close':closeGroup();break;
      case 'open':n.read=true;state.expanded=null;update();window.awSend({type:'open',app:n.app});break;
      case 'refresh':
        if(feed.getAttribute('aria-busy')==='true')break;
        feed.setAttribute('aria-busy','true');
        refreshTimer=setTimeout(()=>feed.removeAttribute('aria-busy'),8000);
        window.awSend({type:'refresh'});break;
    }
    if(e.detail===0&&article)$('[data-id="'+n.id+'"] [data-act="'+act+'"]')?.focus({preventScroll:true});
  });
  document.addEventListener('keydown',e=>{
    if(e.key==='Escape'){
      if(!overlay.hidden)closeGroup();
      else if(state.expanded){
        const id=state.expanded;
        state.expanded=null;render();
        $('[data-id="'+id+'"] [data-act=expand]')?.focus();
      }else if(!$('.find').hidden)search(false);else hideToast();
    }
  });
  let drag=null,suppressUntil=0;
  document.addEventListener('pointerdown',e=>{
   suppressUntil=0;
   const surface=e.target.closest('.surface');
   $$('.revealed').forEach(c=>{if(!c.contains(e.target))c.classList.remove('revealed')});
   if(!surface||e.target.closest('.pin')||e.button!==0)return;
   const owner=surface.closest('.card');
   drag={surface,owner,id:e.pointerId,x:e.clientX,y:e.clientY,base:owner.classList.contains('revealed')?-93:0,dx:0,active:false};
  });
  document.addEventListener('pointermove',e=>{
   const d=drag;if(!d||d.id!==e.pointerId)return;
   const dx=e.clientX-d.x,dy=e.clientY-d.y;
   if(!d.active){
     if(Math.abs(dy)>9&&Math.abs(dy)>Math.abs(dx)){drag=null;return}
     if(Math.abs(dx)<9||dx>0&&!d.base)return;
     d.active=true;d.surface.setPointerCapture(e.pointerId);d.owner.classList.add('swiping')
   }
   d.dx=Math.max(-240,Math.min(0,d.base+dx*d.surface.offsetWidth/d.surface.getBoundingClientRect().width));
   d.surface.style.transform='translateX('+d.dx+'px)';
  });
  function release(e){
   const d=drag;if(!d||d.id!==e.pointerId)return;drag=null;if(!d.active)return;
   d.owner.classList.remove('swiping');d.surface.style.transform='';
   d.owner.classList.toggle('revealed',e.type==='pointerup'&&d.dx<-40);
   if(e.type==='pointerup'){
     suppressUntil=performance.now()+250;
     if(d.dx<-164){const n=state.items.find(n=>n.id===d.owner.dataset.id);if(n)remove(n)}
   }
  }
  document.addEventListener('pointerup',release);
  document.addEventListener('pointercancel',release);
  document.addEventListener('click',e=>{if(performance.now()<suppressUntil&&e.detail){e.preventDefault();e.stopImmediatePropagation();suppressUntil=0}},true);

  window.awRefresh = data=>{
    const requested=feed.getAttribute('aria-busy')==='true';
    clearTimeout(refreshTimer);feed.removeAttribute('aria-busy');
    hideToast();state.expanded=null;
    const seen=new Set();
    state.items=[];
    for(const row of data.items||[]){
      if(!row||typeof row.id!=='string'||!/^[a-zA-Z0-9_-]+$/.test(row.id)||seen.has(row.id)||
        typeof row.app!=='string'||!Object.prototype.hasOwnProperty.call(apps,row.app)||
        !Number.isFinite(row.t)||!Number.isFinite(new Date(row.t).getTime()))continue;
      seen.add(row.id);
      const item={id:row.id,app:row.app,t:row.t,saved:!!row.saved,read:!!row.read};
      if(previewApps.has(item.app)){
        for(const key of previewFields){
          if(typeof row[key]==='string')item[key]=row[key].trim();
        }
      }
      state.items.push(item);
    }
    state.items.sort((a,b)=>b.t-a.t);
    state.group=data.group==='app'?'app':'date';
    state.theme=data.theme==='dark'?'dark':'light';
    theme();render(requested);
    if(requested)notify('Inbox refreshed');
  };
  window.awRefresh(boot);
  setInterval(()=>{
    if(new Date().toDateString()!==today){render();return}
    $$('.ago').forEach(el=>{el.textContent=elapsed(+el.dataset.ts)});
  },30000);
})(boot);
