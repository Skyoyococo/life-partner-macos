(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  const all = selector => Array.from(document.querySelectorAll(selector));
  const text = new TextEncoder(), decoder = new TextDecoder();
  const purpose = text.encode('LifePartner.local.v2');
  let secret = location.hash.slice(1);
  history.replaceState(null, '', location.pathname);
  let key, prefix, pin, sequence = 0, dead = false, paired = false, rights = new Set();
  let current = 'control', queue = Promise.resolve(), viewOn = false, framePending = false, pulling = false;
  let timer, toastTimer, clipName = '', lastPacks = '', lastRoutines = '', lastRecord = 0, polling = false;
  let shotBlob, shotURL, videoURL;
  const concat = (a, b) => {
    const out = new Uint8Array(a.length + b.length);
    out.set(a); out.set(b, a.length); return out;
  };
  function notify(message) {
    $('toast').textContent = message;
    $('toast').hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { $('toast').hidden = true; }, 2600);
  }
  function end(hint = '请在 Mac 上重新开启配对并扫码。') {
    if (dead) return;
    dead = true; paired = false;
    if (key) key.fill(0);
    clearInterval(timer);
    stopFrames();
    cleanShot();
    toggleRights([]);
    updatePanel({});
    $('text').value = ''; $('amount').value = '';
    $('file').textContent = '';
    $('actions').replaceChildren();
    $('code').textContent = '';
    $('upload').value = '';
    clipName = ''; lastRoutines = ''; pin = '';
    for (const name of ['waiting','paused','done']) $(name).textContent = '';
    $('pad').hidden = true; $('disconnect').hidden = true;
    $('pair').hidden = false; $('code').hidden = true;
    $('connection').textContent = '未连接';
    $('pairTitle').textContent = '连接已结束';
    $('pairHint').textContent = hint;
  }
  async function exchange(bytes) {
    if (dead || !key) throw Error('已断开');
    const iv = new Uint8Array(12);
    iv.set(prefix);
    new DataView(iv.buffer).setUint32(8, ++sequence, false);
    const ciphertext = LPCipher.chacha20poly1305(key, iv, purpose).encrypt(bytes);
    const timeout = new AbortController();
    const alarm = setTimeout(() => timeout.abort(), 15000);
    let plain;
    try {
      const r = await fetch('/v1', {
        method:'POST', headers:{'Content-Type':'application/octet-stream', 'X-Life-Partner':'2'},
        mode:'same-origin', redirect:'error', referrerPolicy:'same-origin', cache:'no-store',
        credentials:'omit', body:concat(iv, ciphertext), signal:timeout.signal
      });
      if (!r.ok) throw Error('session');
      const data = new Uint8Array(await r.arrayBuffer());
      iv[8] |= 128;
      if (data.length < 29 || !iv.every((v,i) => v === data[i])) throw Error('nonce');
      plain = LPCipher.chacha20poly1305(key, iv, purpose).decrypt(data.subarray(12));
    } catch (_) {
      end();
      throw Error('连接不可用，请重新配对。');
    } finally { clearTimeout(alarm); }
    if (plain[0] === 0) {
      const answer = JSON.parse(decoder.decode(plain.subarray(1)));
      if (answer.error) throw Error(answer.error);
      return answer;
    }
    if (plain[0] === 1 || plain[0] === 2) return new Blob([plain.subarray(1)], {type:plain[0] === 1 ? 'image/jpeg' : 'application/octet-stream'});
    throw Error('无法读取数据');
  }
  function dispatch(bytes) {
    const pending = queue.then(() => exchange(bytes));
    queue = pending.catch(() => {});
    return pending;
  }
  function send(command, extra = {}) {
    return dispatch(concat(Uint8Array.of(0), text.encode(JSON.stringify({command,...extra}))));
  }
  function report(e) { if (!dead) notify(e.message || '操作失败'); }
  function toggleRights(access) {
    rights = new Set(access);
    all('[data-allow]').forEach(el => el.hidden = !rights.has(el.dataset.allow));
    all('[data-needs]').forEach(el => el.hidden = rights.has(el.dataset.needs));
    if(!rights.has('replay'))$('captionLines').replaceChildren();
    if (!rights.has('clipboard')) $('text').value = '';
    if (!rights.has('screenshot')) cleanShot();
    if (!rights.has('region')) stopFrames();
    if (!rights.has('records')) {
      all('[data-record] b').forEach(b => b.textContent = '');
      $('packs').replaceChildren(); $('spent').textContent = ''; lastPacks = '';
    }
  }

  let fixed = null, lastState = {}, panelSignature = '', jobSignature = '';
  const categories = {general:'基础遥控', movie:'视频', music:'音乐', reader:'阅读', browser:'网页', code:'AI 值班'};
  $('lockDeck').onclick = () => {
    fixed = fixed ? null : {deck:lastState.deck, speed:lastState.speed, bookmark:lastState.bookmark};
    updatePanel(lastState);
  };
  $('jobShow').onclick = () => {
    $('jobList').hidden = !$('jobList').hidden;
    $('jobShow').textContent = $('jobList').hidden ? '查看' : '收起';
  };
  function job(value,option) {
    send('duty',{value,option}).then(data => {
      paint(data);
      if (value==='locate') notify('请到 Mac 查看');
    }).catch(report);
  }
  $('silence').onclick = () => job(lastState.jobs?.quiet ? 'resume' : 'quiet');
  function updateJobs(jobs) {
    const signature = JSON.stringify(jobs || {});
    if (signature === jobSignature) return;
    jobSignature = signature;
    $('jobBar').hidden = !jobs; $('jobItems').replaceChildren();
    if (!jobs) {
      $('jobList').hidden = true;
      $('jobShow').textContent = '查看';
      $('jobSummary').textContent = ''; $('jobTitle').textContent = '';
      return;
    }
    $('jobBar').classList.toggle('waiting',jobs.waiting>0);
    $('jobTitle').textContent = jobs.waiting ? jobs.waiting+' 项等你确认' : jobs.quiet ? '小青已静默' : jobs.listening ? '小青值班中' : '小青值班';
    $('jobSummary').textContent = jobs.items.length ? jobs.running+' 项进行中 · '+jobs.items[0].agent+' '+jobs.items[0].phase : '暂无任务';
    $('silence').textContent = jobs.quiet ? '恢复提醒' : '静默';
    for (const [index,item] of jobs.items.entries()) {
      const b=document.createElement('button');
      b.textContent = item.agent+'  ·  '+ (index+1)+'　'+item.phase+'  ↗';
      b.onclick=()=>job('locate',item.key);
      $('jobItems').appendChild(b);
    }
  }
  function updatePanel(data) {
    lastState=data;
    $('targetInfo').hidden = !data.playerLocked;
    if(document.activeElement !== $('targetPlayer')) $('targetPlayer').value = data.player || 'system';
    $('readingRate').textContent = data.reading ? data.reading+' 像素/秒' : '已停止';
    $('readToggle').textContent = data.reading ? '停止' : '开始';
    $('readToggle').dataset.read = data.reading ? 'stop' : 'start';
    all('[data-read]').forEach(b => { b.disabled = b.id!=='readToggle' && !data.reading; });
    updateJobs(data.jobs);
    const active=rights.has('adaptive') && Object.hasOwn(categories,data.deck);
    if (!active) fixed=null;
    const {deck,speed,bookmark}=fixed || data;
    const available=deck===data.deck;
    const jobs=data.jobs;
    const signature=JSON.stringify([active,deck,speed,bookmark,available,!!fixed,!!data.playerLocked,rights.has('media'),jobs?.items[0]?.key,jobs?.quiet]);
    if(signature===panelSignature)return;
    panelSignature=signature;
    const keys=$('deckKeys'); keys.replaceChildren();
    $('deck').hidden=!active;
    // Keep at least the ordinary remote when the user opted out of AI updates.
    $('standard').hidden=!!active && deck!=='general' && !(deck==='code' && !jobs)
      && !(data.playerLocked && (deck==='reader'||deck==='code'));
    $('handset').dataset.deck=active ? deck : '';
    if(!active)return;
    $('deckTitle').textContent=categories[deck]+' · '+(fixed?'已固定':'跟随 Mac');
    $('lockDeck').textContent=fixed?'解除固定':'固定';
    $('lockDeck').setAttribute('aria-pressed',String(!!fixed));
    const info=$('deckInfo');
    info.textContent=!available?'已切换应用，专用键暂停。':deck==='code'&&!jobs?'请在配对面板允许「小青值班动态」。':'';
    info.hidden=!info.textContent;
    function key(label,value,kind='adaptive',main=false) {
      const b=document.createElement('button');
      b.textContent=label; b.dataset.op=value;
      if(main)b.className='primary';
      b.disabled=kind==='adaptive'&&(!available || (!!data.playerLocked && (deck==='movie'||deck==='music')));
      b.onclick=()=>{
        if (kind==='duty') {
          if(value==='progress') { $('jobList').hidden=false; $('jobShow').textContent='收起'; $('jobList').scrollIntoView({block:'nearest'}); }
          else job(value,jobs.items[0]?.key);
          return;
        }
        send(kind,{value,option:value==='play' && data.playerLocked ? 'locked' : deck}).then(()=>{
          if(value==='bookmark')notify('正在 Mac 标记阅读位置');
        }).catch(report);
      };
      keys.appendChild(b);
    }
    if(deck==='movie'||deck==='music'){
      if(rights.has('media'))key('播放 / 暂停','play','media',true);
      if(deck==='movie'){
        key('↶ 退 10 秒','earlier'); key('进 10 秒 ↷','later');
      } else {key('上一首','previous');key('下一首','next');}
      if(rights.has('media')) {key('−  小声','down','media');key('＋  大声','up','media');}
      if(speed){key('减速','slower');key('加速','faster');key('恢复原速','normal');}
      if(rights.has('media'))key('静音','mute','media');
    } else if(deck==='reader'){
      if(bookmark)key('记住这页','bookmark','adaptive',true);
      key('上一页','previous');key('下一页','next');key('缩小','smaller');key('放大','bigger');
    } else if(deck==='browser'){
      key('后退','back');key('前进','forward');key('上个标签','prevTab');key('下个标签','nextTab');
      if(rights.has('media')) {key('向上滑','previous','media');key('向下滑','next','media');key('播放 / 暂停','play','media',true);}
    } else if(deck==='code'&&jobs){
      if(jobs.items.length)key('在 Mac 定位任务 ↗','locate','duty',true);
      key(jobs.quiet?'恢复提醒':'静默', jobs.quiet?'resume':'quiet','duty');
      key('全部任务','progress','duty');
    }
  }
  let pinnedSignature = '';
  function renderButtons(data) {
    const rows = rights.has('buttons') ? (data.buttons || []) : [];
    const signature = JSON.stringify(rows);
    if (pinnedSignature === signature) return;
    pinnedSignature = signature;
    $('playerButtons').replaceChildren();
    $('buttonTip').hidden = rows.length > 0;
    for (const item of rows) {
      const button = document.createElement('button');
      button.type = 'button';
      button.textContent = item.title;
      button.disabled = !item.active;
      button.addEventListener('click', async () => {
        if (!rights.has('buttons') || button.disabled) return;
        button.disabled = true;
        try { paint(await send('button', {value:item.id})); }
        catch (error) { report(error); }
        finally { if (button.isConnected) button.disabled = !item.active; }
      });
      $('playerButtons').append(button);
    }
  }
  function paint(data) {
    if (data.status !== 'linked' || dead) return;
    if (!paired) {
      $('pair').hidden = true; $('pad').hidden = false;
      $('connection').textContent = '已连接到 Mac';
      paired = true;
    }
    toggleRights(data.access || []);
    renderButtons(data);
    updatePanel(data);
    if (data.counts) {
      all('[data-record]').forEach(el => el.querySelector('b').textContent = data.counts[Number(el.dataset.record)]);
      $('spent').textContent = data.counts[3];
      const packed = JSON.stringify([data.pack,data.packs]);
      if (packed !== lastPacks) {
        lastPacks = packed;
        $('packs').replaceChildren(new Option(data.pack ? '当前 · '+data.pack : '跟随 Mac', ''));
        (data.packs || []).filter(pack => pack !== data.pack).forEach(pack => $('packs').add(new Option(pack,pack)));
      }
    }
    const routines = JSON.stringify(data.routines || []);
    if (lastRoutines !== routines) {
      lastRoutines = routines;
      $('actions').replaceChildren();
      $('actionHint').hidden = (data.routines || []).length > 0;
      (data.routines || []).forEach(r => {
        const button = document.createElement('button');
        button.textContent = r.title;
        button.onclick = () => send('routine',{value:r.id}).then(() => notify('已运行')).catch(report);
        $('actions').appendChild(button);
      });
    }
    clipName = data.file || '';
    $('file').textContent = clipName ? clipName + ' · ' + data.size : '等待 Mac 分享文件';
    $('saveFile').hidden = !clipName;
    for (const name of ['waiting','paused','done']) $(name).textContent = data[name] ?? 0;
    if (!data.region) stopFrames();
    $('view').disabled = !data.region;
    $('view').textContent = data.region ? (viewOn ? '暂停查看' : '查看实时选区') : '等待 Mac 框选画面';
    $('shot').disabled = data.shot === 'waiting';
    $('shotHint').textContent = data.shot === 'waiting' ? '请在 Mac 上确认截图请求' : '每次都需在 Mac 上确认。';
    if (data.shot === 'ready' && !pulling && current === 'screen') {
      pulling = true;
      send('shot').then(blob => {
        if (dead || !rights.has('screenshot')) return;
        cleanShot();
        shotBlob = blob; shotURL = URL.createObjectURL(blob);
        $('shotView').src = shotURL; $('shotView').hidden = false; $('saveShot').hidden = false;
      }).catch(report).finally(() => { pulling = false; });
    }
  }
  async function refresh() {
    if (dead || document.hidden || polling) return;
    polling = true;
    try { paint(await send('state')); } catch (e) { report(e); } finally { polling = false; }
  }
  async function begin() {
    try {
      if (!/^[a-zA-Z0-9_-]{43}$/.test(secret)) { end('请用手机扫描 Mac 上的配对二维码。'); return; }
      key = Uint8Array.from(atob(secret.replace(/-/g,'+').replace(/_/g,'/')+'='), c => c.charCodeAt(0));
      secret = '';
      prefix = crypto.getRandomValues(new Uint8Array(8));
      pin = String(crypto.getRandomValues(new Uint32Array(1))[0] % 1000000).padStart(6,'0');
      await send('hello',{value:pin});
      $('code').textContent=pin; $('code').hidden=false;
      $('connection').textContent='等待 Mac 确认'; $('pairTitle').textContent='核对连接码';
      $('pairHint').textContent='请在 Mac 上核对这六位数，确认一致后允许连接。';
      $('disconnect').hidden=false;
      timer = setInterval(refresh, 1800);
    } catch (e) { end(); }
  }
  $('disconnect').onclick = async () => { try { await send('disconnect'); } catch (_) {} end('已断开，可在 Mac 上重新配对。'); };
  $('getLines').onclick=async()=>{
    try{
      const {lines}=await send('replay');
      if(dead || !rights.has('replay') || current!=='screen')return;
      $('captionLines').replaceChildren();
      for (const line of lines) {
        const p=document.createElement('p');
        p.textContent=line; $('captionLines').appendChild(p);
      }
      if(!lines.length)notify('暂时没有字幕');
    }catch(e){report(e);}
  };
  $('weekday').textContent=new Date().toLocaleDateString('zh-CN',{weekday:'long',month:'long',day:'numeric'});
  all('[data-tab]').forEach(b => b.onclick = () => {
    current=b.dataset.tab;
    if (current !== 'screen') {stopFrames(); $('captionLines').replaceChildren();}
    all('[data-tab]').forEach(x => {x.classList.toggle('selected',x===b); x.setAttribute('aria-pressed', String(x===b));});
    all('[data-page]').forEach(x => x.hidden=x.dataset.page!==current);
    refresh();
  });
  all('[data-key]').forEach(b => b.onclick=()=>{
    send('media',{value:b.dataset.key, option:b.dataset.key==='play' && lastState.playerLocked ? 'locked' : undefined}).catch(report);
  });
  $('targetPlayer').onchange=async event=>{
    const select=event.target;
    select.blur();
    try { paint(await send('player',{value:select.value})); }
    catch(e){select.value=lastState.player || 'system';report(e);}
  };
  all('[data-read]').forEach(b => b.onclick=()=>send('reading',{value:b.dataset.read}).then(paint).catch(report));
  let mode='scroll', active, pendingX=0,pendingY=0, sending=false;
  const track=$('track');
  all('[data-mode]').forEach(b=>b.onclick=()=>{
    pendingX=0;pendingY=0;active=null;
    track.classList.remove('active');
    mode=b.dataset.mode;
    $('trackLabel').textContent=mode==='scroll'?'在这里上下滑动':'滑动移动，轻触单击';
    $('touchTip').textContent=mode==='scroll'?'将 Mac 的鼠标放在要滚动的页面上。':'先在 Mac 上允许触控板并收起配对面板。';
    all('[data-mode]').forEach(x=>x.classList.toggle('selected',x===b));
  });
  async function flush() {
    if (sending || dead || (!pendingX && !pendingY)) return;
    const x=Math.min(460,Math.max(-460,Math.round(pendingX)));
    const y=Math.min(460,Math.max(-460,Math.round(pendingY)));
    pendingX=0;pendingY=0;sending=true;
    try { await send(mode,{x,y}); } catch (e) {report(e);active=null;track.classList.remove('active');}
    finally {
      sending=false;
      if(pendingX || pendingY) {
        if(active)requestAnimationFrame(flush);
        else void flush();
      }
    }
  }
  track.addEventListener('pointerdown', e => {
    if (!e.isPrimary) return;
    if(!rights.has(mode==='move'?'pointer':'media')){notify('请先在 Mac 上授权这项功能');return;}
    if (e.isTrusted) track.setPointerCapture(e.pointerId);
    track.classList.add('active');
    active={id:e.pointerId,time:Date.now(),x:e.clientX,y:e.clientY,distance:0};
  });
  track.addEventListener('pointermove',e=>{
    if(!active || active.id!==e.pointerId) return;
    const dx=e.clientX-active.x,dy=e.clientY-active.y;
    active.distance+=Math.hypot(dx,dy);active.x=e.clientX;active.y=e.clientY;
    if(active.distance<4)return;
    pendingX+=mode==='move'?dx*1.65:0;
    pendingY+=dy*(mode==='move'?1.65:2.4);
    if(!sending)requestAnimationFrame(flush);
  });
  function finishTouch(e) {
    if (!active || active.id !== e.pointerId) return;
    // Deliver the last movement even if the next animation frame is deferred.
    if(e.type==='pointerup')void flush();
    else {pendingX=0;pendingY=0;}
    if(e.type==='pointerup' && mode==='move' && active.distance<4 && Date.now()-active.time<450) send('tap').catch(report);
    active=null;track.classList.remove('active');
  }
  ['pointerup','pointercancel','lostpointercapture'].forEach(k=>track.addEventListener(k,finishTouch));

  async function record(choice,value,option) {
    if(Date.now()-lastRecord<850){notify('刚刚操作过，请稍等');return;}
    lastRecord=Date.now();
    try{
      paint(await send('record',{choice,value,option}));
      notify('已记录，Mac 上可以撤回');
      if(choice===3)$('amount').value='';
    }catch(e){report(e);}
  }
  all('[data-record]').forEach(b=>b.onclick=()=>record(Number(b.dataset.record),undefined,$('packs').value));
  $('cost').onclick=()=>record(3,$('amount').value,$('category').value);
  $('push').onclick=()=>send('writeClip',{value:$('text').value}).then(()=>notify('已发到 Mac 剪贴板')).catch(report);
  $('pull').onclick=async()=>{
    try {
      const result=await send('readClip');
      $('text').value=result.text;
      notify('已取回，点下方按钮复制到手机');
    }catch(e){report(e);}
  };
  $('copy').onclick=async()=>{
    const t=$('text');t.focus();t.select();t.setSelectionRange(0,t.value.length);
    try{
      if(navigator.clipboard && navigator.clipboard.writeText) await navigator.clipboard.writeText(t.value);
      else if(!document.execCommand('copy'))throw Error();
      notify('已复制到手机');
    }catch(_){notify('已全选，请长按文本选择复制');}
  };
  function save(blob,name) {
    if(!(blob instanceof Blob))return;
    const a=document.createElement('a'),url=URL.createObjectURL(blob);
    a.download=name.replace(/[\\/\u0000-\u001f]/g,'_');a.href=url;
    document.body.appendChild(a);a.click();a.remove();
    setTimeout(()=>URL.revokeObjectURL(url),20000);
  }
  $('photo').onclick=()=>$('upload').click();
  $('upload').onchange=async()=>{
    const file=$('upload').files[0];$('upload').value='';
    if(!file)return;
    if(!file.type.startsWith('image/') || file.size>40*1024*1024){notify('请选择 40 MiB 内的照片');return;}
    $('photo').disabled=true;
    try{
      const img=await createImageBitmap(file);
      const scale=Math.min(1,2400/Math.max(img.width,img.height));
      const canvas=document.createElement('canvas');
      canvas.width=Math.max(1,Math.round(img.width*scale));canvas.height=Math.max(1,Math.round(img.height*scale));
      const context=canvas.getContext('2d');
      context.fillStyle='white';context.fillRect(0,0,canvas.width,canvas.height);
      context.drawImage(img,0,0,canvas.width,canvas.height);img.close();
      const blob=await new Promise(resolve=>canvas.toBlob(resolve,'image/jpeg',0.9));
      if(!blob || blob.size>6*1024*1024)throw Error('照片太大，请缩小后重试');
      await dispatch(concat(Uint8Array.of(1),new Uint8Array(await blob.arrayBuffer())));
      notify('已放进桌宠背包');
    }catch(e){notify(e.message || '发送失败，请换一张照片');}
    finally{$('photo').disabled=false;}
  };
  $('saveFile').onclick=async()=>{
    const name=clipName;
    if(!name)return;
    try{save(await send('download',{value:name}),name);}catch(e){report(e);}
  };
  function cleanShot(){
    if(shotURL)URL.revokeObjectURL(shotURL);shotBlob=null;shotURL=null;
    $('shotView').removeAttribute('src');$('shotView').hidden=true;$('saveShot').hidden=true;
  }
  $('shot').onclick=()=>send('requestShot').then(paint).catch(report);
  $('saveShot').onclick=()=>save(shotBlob,'Life Partner.jpg');
  function stopFrames(){
    viewOn=false;$('video').hidden=true;
    if(videoURL)URL.revokeObjectURL(videoURL);
    videoURL=null;$('video').removeAttribute('src');
    $('view').textContent='查看实时选区';
  }
  async function getFrame(){
    if(!viewOn || dead || document.hidden || current!=='screen' || framePending)return;
    framePending=true;
    try{
      const blob=await send('view');
      if(viewOn && !dead && !document.hidden && current==='screen'){
        const old=videoURL;videoURL=URL.createObjectURL(blob);
        $('video').src=videoURL;$('video').hidden=false;
        if(old)URL.revokeObjectURL(old);
      }
    }catch(e){stopFrames();report(e);}
    finally{framePending=false;if(viewOn)setTimeout(getFrame,480);}
  }
  $('view').onclick=()=>{
    if(viewOn)stopFrames();
    else{viewOn=true;$('view').textContent='暂停查看';getFrame();}
  };
  document.addEventListener('visibilitychange',()=>{
    if(document.hidden){stopFrames();active=null;track.classList.remove('active');pendingX=0;pendingY=0;}
    else refresh();
  });
  window.addEventListener('pagehide',()=>{end('页面已关闭，请在 Mac 重新配对。');});
  begin();
})();
