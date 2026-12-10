const asset = 'assets/';
const films = [
  { name:'潮汐之外', original:'BEYOND THE TIDE', year:2025, image:0, wide:'ocean', time:64, total:169 },
  { name:'荒原档案', original:'DUST LINE', year:2025, image:1, wide:'desert', series:true, time:24, total:45 },
  { name:'冰下回声', original:'BLUE ECHO', year:2024, image:2 },
  { name:'深夜来信', original:'AFTER MIDNIGHT', year:2024, image:3, watched:true },
  { name:'雾中瞭望塔', original:'THE LOOKOUT', year:2025, image:4, series:true },
  { name:'白昼尽头', original:'LAST DAYLIGHT', year:2023, image:5, time:31, total:112 },
  { name:'末班列车', original:'THE LAST TRAIN', year:2024, image:6, watched:true },
  { name:'海岸慢信', original:'LETTERS FROM THE COAST', year:2022, image:7 },
  { name:'北港', original:'NORTH HARBOR', year:2023, image:8 },
  { name:'余音', original:'AFTER THE NOTE', year:2022, image:9 },
  { name:'绿影', original:'VERDANT SHADE', year:2025, image:10 },
  { name:'鲸落之前', original:'BEFORE THE WHALE FALL', year:2021, image:11 },
  { name:'镜中剧本', original:'THROUGH THE GLASS', year:2023, image:12 },
  { name:'回航坐标', original:'THE HEADING HOME', year:2024, image:13 }
];
const episodeLists = {
  1:[['尘暴来临前','沙暴封锁了南线，林遥回到废弃变电站，寻找失踪同事最后留下的信号。',45,'desert'],['没有署名的电报','一份年代久远的电报改变了调查的方向。',48,'tile-6'],['沿着断线追踪','林遥循着荒漠上的输电线向北，抵达一处无人记录的站点。',43,'tile-4'],['末端信号','台站终于接收到来自北坡的回音。',49,'tile-7']],
  2:[['北站','在第一场雪到来之前，调查小组抵达北站。',46,'tile-2'],['返回线路','有人在日志中留下了回家的路线。',42,'tile-6']]
};
const screens = {home:'首页', library:'媒体库', movie:'电影详情', series:'剧集详情', player:'独立播放器'};
const states = {
  home:{normal:'正常',hover:'卡片悬浮',loading:'加载中',empty:'空白',error:'服务器离线'},
  library:{normal:'正常',hover:'海报悬浮',filter:'筛选展开',loading:'加载中',empty:'无匹配结果',error:'加载失败'},
  movie:{normal:'正常',version:'版本选择',unwatched:'未观看',watched:'已观看',loading:'加载中',error:'详情不可用'},
  series:{normal:'当前剧集',season:'第二季',loading:'加载中',empty:'季内无剧集',error:'剧集加载失败'},
  player:{normal:'控制栏显示',playing:'播放中 · 闲置隐藏',fullscreen:'全屏预览',audio:'音轨菜单',subtitles:'字幕菜单',diagnostic:'快速诊断',bright:'亮场毛玻璃',opaque:'降低透明度',buffering:'缓冲中',ended:'剧集结束',movieEnded:'电影结束',sync:'进度待同步',error:'播放失败'}
};
const params = new URLSearchParams(location.search);
const stage = document.querySelector('#stage');
const nav = document.querySelector('#screens');
const state = document.querySelector('#state');
const initial = params.get('screen');
let page = Object.hasOwn(screens, initial) ? initial : 'home';
let mode = Object.hasOwn(states[page], params.get('state')) ? params.get('state') : 'normal';
let media = page === 'series' || mode === 'ended' ? 1 : 0;
let playerMedia = media;
let library = '电影';
let season = Number(mode === 'season') + 1;
let episode = 0;
let playerSeason = 1;
let playerEpisode = 0;
let previous = null;
let collapsed = false;
const favorites = new Set();
let filter = '全部';
let sorted = false;
let menu = '';
let version = '4K UHD';
let pendingVersion = version;
let playing = mode === 'playing';
let currentTime = mode === 'ended' ? 45 * 60 : mode === 'movieEnded' ? 169 * 60 : 64 * 60;
let volume = true;
let audio = 0;
let subtitles = 1;
let hideTimer;
let clickTimer;
let previousLayout;
let searchOpen = false;
let searchValue = '';
if (params.has('capture')) document.body.classList.add('capture');

const icon = n => '<span class="icon" aria-hidden="true" data-symbol="' + n + '"></span>';
const button = (name, symbol, action, css = 'icon-button') => '<button type="button" class="' + css + '" aria-label="' + name + '" title="' + name + '" data-action="' + action + '">' + icon(symbol) + '</button>';
const labelButton = (name, symbol, action, css = 'ghost secondary') => '<button type="button" class="' + css + '" data-action="' + action + '">' + (symbol ? icon(symbol) : '') + name + '</button>';
const ticks = (s) => new Date(s * 1000).toISOString().slice(11,19);
const picture = (name, css = '') => '<img class="' + css + '" src="' + asset + name + '.jpg" alt="">';
const traffic = '<div class="traffic" aria-hidden="true"><i></i><i></i><i></i></div>';
const navItem = (name, symbol, on, action) => '<button class="nav-item" data-action="' + action + '" aria-current="' + on + '">' + icon(symbol) + name + '</button>';

function sidebar(){
  const down = mode === 'error' && page === 'home';
  return '<aside class="sidebar">' + traffic + '<div class="brand"><span class="brand-mark">' + icon('play.rectangle') + '</span>Private Cinema</div>' +
    '<div class="group"><h3>浏览</h3>' + navItem('首页','house',page==='home'&&!searchOpen,'go:home') +
      navItem('搜索','magnifyingglass',searchOpen,'search') + '</div>' +
    '<div class="group"><h3>媒体库</h3>' + navItem('电影','film',page==='library'&&library==='电影'&&!searchOpen,'library:电影') +
      navItem('电视剧','tv',page==='library'&&library==='电视剧'&&!searchOpen,'library:电视剧') + '</div>' +
    '<div class="group"><h3>我的</h3>' + navItem('收藏','heart',page==='library'&&library==='收藏'&&!searchOpen,'library:收藏') + '</div>' +
    '<button class="server" data-action="menu:server"><span class="dot ' + (down?'offline':'') + '"></span><span>Jellyfin<small>' + (down?'连接中断':'已连接 · 家庭服务器') +
    '</small></span></button></aside>';
}
function toolbar(){
  return '<div class="toolbar">' + (collapsed?traffic:'') + button('切换侧边栏','sidebar.left','sidebar') +
    (['movie','series'].includes(page) && !searchOpen ? button('返回','chevron.left','back') + '<span class="breadcrumb">' + (previous?.page==='library'?previous.library:'首页') + '</span>' : '') +
    '<button class="ghost search" data-action="search">' + icon('magnifyingglass') + '搜索 <span class="muted">⌘F</span></button></div>';
}
function card(id, wide = false, hover = false){
  const f = films[id];
  
  const img = wide ? f.wide ?? 'tile-'+id : 'tile-'+id;
  const meta = wide ? id===1 ? 'S01 E01 · 剩余 21 分钟' : '剩余 ' + (f.total-f.time) + ' 分钟' : f.year;
  return '<article class="card ' + (wide?'wide ':'') + (hover?'example-hover':'') + '">' +
    '<button class="card-body" data-action="detail:' + id + '"><span class="cover">' + picture(img) +
    (!wide?'<span class="cover-copy">' + f.original + '</span>':'') +
    (f.watched?'<span class="watched" title="已观看">' + icon('checkmark') + '<span class="visually-hidden">已观看</span></span>':'') +
    (wide&&f.time?'<span class="img-progress" aria-hidden="true"><b style="width:' + f.time/f.total*100 + '%"></b></span>':'') +
    '</span><span class="card-name">' + f.name + '</span><span class="card-meta">' + meta + '</span></button>' +
    button('播放《'+f.name+'》','play.fill','play:'+id,'icon-button play-overlay') + '</article>';
}
const grid = ids => '<div class="poster-grid">' + ids.map((id, i) => card(id,false,mode==='hover'&&i===1)).join('') + '</div>';
const skeleton = (number, wide = false) => '<div aria-label="正在加载" aria-busy="true" class="' + (wide?'continue-grid':'poster-grid') + '">' +
  Array.from({length:number},()=>'<div aria-hidden="true" class="card skeleton '+(wide?'wide':'')+'"><span class="cover"></span><span class="card-name">加载中</span><span class="card-meta">加载中</span></div>').join('') + '</div>';
const empty = (symbol, title, description, actions='') => '<div class="blank" role="status">' + icon(symbol) + '<h3 class="subhead">' + title + '</h3><p>' + description + '</p><div class="actions">' + actions + '</div></div>';
function resumeShelf(){
  const ids = [1,0,5];
  return '<div class="resume-grid" aria-busy="'+(mode==='loading')+'">'+ids.map((id,index)=>{
    const film = films[id];
    const css = index===0?'resume-lead':'resume-compact';
    if(mode==='loading') return '<div class="resume '+css+' resume-placeholder" aria-hidden="true"></div>';
    const remaining = film.total-film.time;
    const status = id===1?'第 1 季 · 第 1 集':'电影';
    const progress = '<span class="resume-progress" aria-hidden="true"><i style="width:'+100*film.time/film.total+'%"></i></span>';
    return '<article class="resume '+css+(index===0&&mode==='hover'?' example-hover':'')+'">'+
      '<button class="resume-body" data-action="detail:'+id+'"><span class="resume-image">'+picture(film.wide??'tile-'+id)+'</span>'+
      '<span class="resume-copy"><span class="resume-context">'+status+'</span><strong>'+film.name+'</strong>'+
      '<span class="resume-remaining">剩余 '+remaining+' 分钟</span>'+progress+'</span></button>'+
      button('续播《'+film.name+'》','play.fill','play:'+id,'icon-button resume-play')+'</article>';
  }).join('')+'</div>';
}
function home(){
  const header = '<h2 class="visually-hidden">首页</h2>';
  if(mode==='error') return header + empty('wifi.slash','无法连接家庭服务器','连接恢复后可继续浏览媒体。',labelButton('重试','arrow.clockwise','reset')+labelButton('服务器设置',null,'menu:server'));
  const shelf = (name, content, action='') => '<section class="shelf"><div class="section-heading"><h3 class="subhead">' + name + '</h3>' + action + '</div>' + content + '</section>';
  if(mode==='empty') return header + shelf('继续观看', empty('clock','还没有观看进度','开始播放后，可在这里接着看。',labelButton('浏览电影','film','library:电影'))) + shelf('最近添加','<p class="muted">媒体库暂无内容。</p>');
  return header + shelf('继续观看',resumeShelf()) +
    shelf('最近添加',mode==='loading'?skeleton(6):grid([2,3,4,5,6,7]), labelButton('电影库','chevron.right','library:电影','ghost shelf-link'));
}
function popup(question, items, visible){
  if (!visible) return '';
  return '<div class="popover" aria-label="' + question + '"><h3>' + question + '</h3>' +
    items.map(([name, action, checked])=>'<button data-action="' + action + '">' + name + (checked?icon('checkmark'):'') + '</button>').join('') + '</div>';
}
function libraryPage(){
  const ids = library==='电视剧'?[1,4]:library==='收藏'?Array.from(favorites):[0,2,3,5,6,7,8,9,10,11,12,13];
  const results = ids.filter(id=>filter==='全部'|| (filter==='已观看'?films[id].watched:!films[id].watched));
  if(sorted) results.sort((a,b)=>films[b].year-films[a].year);
  const title = '<div class="page-heading"><div><p class="library-context">'+(library==='收藏'?'我的':'媒体库')+'</p><h2 class="page-title">' + library + '</h2></div><div class="tools"><span class="muted count">' + (mode==='loading'||mode==='error'?'媒体库':mode==='empty'?'0 部':results.length+' 部') +
    '</span><span class="anchor">' + labelButton(sorted?'发行年份':'最近添加','arrow.up.arrow.down','menu:sort') +
    popup('排序',[['最近添加','sort:recent',!sorted],['发行年份','sort:year',sorted]],menu==='sort') + '</span><span class="anchor">' +
    labelButton(filter==='全部'?'筛选':filter,'line.3.horizontal.decrease','menu:filter') +
    popup('观看状态',['全部','未观看','已观看'].map(f=>[f,'filter:'+f,filter===f]),menu==='filter'||mode==='filter') + '</span></div></div>';
  if(mode==='loading') return title+skeleton(6);
  if(mode==='error') return title+empty('exclamationmark.circle','媒体库加载失败','检查服务器连接后重试。',labelButton('重试','arrow.clockwise','reset'));
  if(mode==='empty'||!results.length) return title+empty('film',library==='收藏'?'暂无收藏':'没有符合条件的影片',library==='收藏'?'收藏的影片会出现在这里。':'试试清除筛选条件。',library==='收藏'?'':labelButton('清除筛选',null,'filter:全部'));
  return title+grid(results);
}
function detail(){
  if(mode==='loading') return '<div class="pad"><h2 class="page-title">正在载入详情</h2><div class="shelf">'+skeleton(3,true)+'</div></div>';
  if(mode==='error') return empty('exclamationmark.circle','暂时无法载入详情','可以重试或返回原页面。',labelButton('重试','arrow.clockwise','reset')+labelButton('返回',null,'back'));
  const series = page==='series';
  const f = films[media];
  const actions = series ? labelButton(season===1?'继续观看 第 1 集':'播放第 1 集','play.fill','play:'+media+':0','primary') :
    labelButton(mode==='unwatched'?'播放':mode==='watched'?'重新播放':f.time?'继续观看':'播放','play.fill','play:'+media,'primary') +
    (media===0 ? labelButton(version+' 版本','chevron.down','version') : '');
  return '<div class="hero '+(series?'series':'')+'">'+picture(f.wide??'tile-'+media,'hero-art')+'<div class="hero-copy"><h2>'+f.name+
    '</h2><p class="filmtype">'+f.original+'</p><div class="metadata">'+f.year+' · '+(series?'悬疑 / 剧情 · 2 季':media===0?'科幻 / 剧情 · 2 小时 49 分钟':'电影')+
    '</div><div class="actions">'+actions+button(favorites.has(media)?'取消收藏':'收藏',favorites.has(media)?'heart.fill':'heart','favorite','icon-button secondary')+
    (!series?'<span class="anchor">'+button('更多操作','ellipsis','menu:more','icon-button secondary')+popup('更多操作',[['从头播放','restart:'+media,false]],menu==='more')+'</span>':'')+
    '</div>'+(!series&&f.time&&mode==='normal'?'<div class="hero-progress"><span class="resume-progress"><i style="width:'+f.time/f.total*100+'%"></i></span><span>剩余 '+(f.total-f.time)+' 分钟</span></div>':'')+
    '</div></div><div class="detail-content">'+(series ? episodes() : movieInfo())+'</div>';
}
function movieInfo(){
  return '<div class="movie-info"><section class="synopsis"><h3 class="subhead">剧情简介</h3><p>' +
    (media===0?'一艘研究船驶入不断抬升的潮汐线，船员发现海面下传来的信号与一场多年前的失踪有关。随着归航窗口逐渐关闭，他们必须决定是否继续驶向坐标之外。':'一段意料之外的旅程，让沉默多年的故事重新浮出水面。') +
    '</p></section><section class="spec-panel"><h3 class="subhead">媒体规格</h3><dl class="spec">' +
    ((media===0&&version==='4K UHD')?'<div><dt>视频</dt><dd>3840 × 2160 · HEVC</dd></div><div><dt>动态范围</dt><dd>HDR10</dd></div><div><dt>原声音轨</dt><dd>英语 · TrueHD 7.1</dd></div>':'<div><dt>视频</dt><dd>1920 × 1080 · H.264</dd></div><div><dt>动态范围</dt><dd>SDR</dd></div><div><dt>原声音轨</dt><dd>英语 · AAC 2.0</dd></div>') +
    '<div><dt>字幕</dt><dd>简体中文、英语</dd></div></dl></section></div>';
}
function episodes(){
  const header = '<div class="section-heading"><h3 class="subhead">剧集</h3><label><span class="visually-hidden">选择季</span><select class="season-select" id="seasons"><option value="1" '+(season===1?'selected':'')+'>第 1 季</option><option value="2" '+(season===2?'selected':'')+'>第 2 季</option></select></label></div>';
  if(mode==='empty') return header+empty('tv','本季暂无剧集','可以切换到其他季。');
  return header+'<div class="episodes">'+episodeLists[season].map(([title,desc,time,img],i)=>'<article class="episode '+(episode===i?'selected':'')+'">' +
    '<button class="episode-body" data-action="episode:'+i+'" aria-pressed="'+(episode===i)+'"><span class="episode-cover">'+picture(img)+
    (season===1&&i===0?'<span class="img-progress"><b style="width:53%"></b></span>':'')+
    '</span><span><span class="metadata">第 '+(i+1)+' 集 · '+time+' 分钟'+(season===1&&i===0?' · 正在观看':season===1&&i===1?' · 下一集':'')+
    '</span><strong>'+title+'</strong>'+(episode===i?'<p>'+desc+'</p>':'')+'</span></button>'+
    button('播放 '+title,'play.fill','play:'+media+':'+i,'icon-button secondary')+'</article>').join('')+'</div>';
}
function versionSheet(){
  if(mode!=='version') return '';
  return '<div class="sheet-back"><div class="sheet" role="dialog" aria-modal="true" aria-label="选择媒体版本"><h3 class="subhead">选择媒体版本</h3>'+
    ['4K UHD','1080p'].map((v,i)=>'<label><input type="radio" name="version" value="'+v+'" '+(v===pendingVersion?'checked':'')+'> '+v+
      '<span class="muted"> · '+(i===0?'HEVC · HDR10':'H.264 · SDR')+'</span></label>').join('')+
    '<div class="actions">'+labelButton('取消',null,'reset')+labelButton('使用此版本',null,'apply-version','primary')+'</div></div></div>';
}
function search(){
  const ids = films.map((f,i)=>({...f,i})).filter(f=>searchValue&&(f.name.includes(searchValue)||f.original.toLowerCase().includes(searchValue.toLowerCase()))).map(f=>f.i);
  return '<h2 class="page-title">搜索</h2><input class="search-input" id="search-input" placeholder="输入片名" aria-label="输入片名"><div class="shelf" id="search-results">'+
    (ids.length?grid(ids):'<p class="muted">'+(searchValue?'没有相符的示例影片。':'搜索片名或原名。')+'</p>')+'</div>';
}
function browserWindow(){
  const server = menu==='server'?'<div class="sheet-back"><div class="sheet" role="dialog" aria-modal="true" aria-label="服务器设置"><h3 class="subhead">服务器设置</h3><p class="muted">家庭服务器 · Jellyfin</p><div class="actions">'+labelButton('关闭',null,'dismiss')+'</div></div></div>':'';
  const content = searchOpen?search():page==='home'?home():page==='library'?libraryPage():detail();
  return '<section class="window '+(collapsed?'collapsed ':'')+'screen-'+(searchOpen?'search':page)+'" aria-label="Private Cinema 主窗口">'+(collapsed?'':sidebar())+'<main class="main">'+toolbar()+
    '<div class="scroll '+(searchOpen||page==='home'||page==='library'?'pad':'')+'">'+content+'</div></main>'+versionSheet()+server+'</section>';
}
function player(){
  const f = films[playerMedia];
  const ep = f.series?episodeLists[playerSeason][playerEpisode]:null;
  const duration = (ep?.[2]??f.total??112)*60;
  const time = Math.min(currentTime,duration);
  const progress = time/duration*100;
  const shownMenu = menu || (['audio','subtitles','diagnostic'].includes(mode)?mode:'');
  const diagnostic = shownMenu==='diagnostic'?'<div class="popover diag"><h3>快速播放诊断</h3><dl class="spec"><div><dt>播放方式</dt><dd>Direct Play</dd></div><div><dt>解码</dt><dd>VideoToolbox</dd></div><div><dt>视频</dt><dd>HEVC / 2160p</dd></div><div><dt>动态范围</dt><dd>HDR10 → SDR</dd></div><div><dt>渲染丢帧</dt><dd>0</dd></div></dl></div>':'';
  const timeline = '<div class="timeline"><span id="played-time">'+ticks(time)+'</span><input id="timeline" aria-label="播放进度" type="range" min="0" max="'+duration+'" value="'+time+'" style="--played:'+progress+'%;--buffer:'+Math.min(100,progress+14)+'%"><span id="remaining-time">−'+ticks(duration-time)+'</span></div>';
  const controls = '<div class="glass">'+timeline+'<div class="player-actions"><div>'+
    button(volume?'静音':'取消静音',volume?'speaker.wave.2':'speaker.slash','volume')+
    '<span class="anchor">'+button('快速播放诊断','info.circle','menu:diagnostic')+diagnostic+'</span></div><div class="center">'+
    button('后退 5 秒','gobackward.5','seek:-5')+button(playing?'暂停':'播放',playing?'pause.fill':'play.fill','toggle','icon-button play-main')+
    button('前进 5 秒','goforward.5','seek:5')+'</div><div class="right"><span class="anchor">'+button('音轨','waveform','menu:audio')+
    popup('音轨',[['英语 · TrueHD 7.1','audio:0',audio===0],['普通话 · AAC 2.0','audio:1',audio===1]],shownMenu==='audio')+
    '</span><span class="anchor">'+button('字幕','captions.bubble','menu:subtitles')+
    popup('字幕',[['关闭字幕','subtitles:0',subtitles===0],['简体中文','subtitles:1',subtitles===1],['英语','subtitles:2',subtitles===2]],shownMenu==='subtitles')+
    '</span>'+button('切换全屏','arrow.up.left.and.arrow.down.right','fullscreen')+'</div></div></div>';
  const title = mode==='fullscreen'?'':'<header class="player-title">'+traffic+'<strong>'+f.name+(ep?' · '+ep[0]:'')+'</strong>'+button('关闭播放器','xmark','close-player')+'</header>';
  const end = ['ended','movieEnded'].includes(mode);
  const message = end?'<div class="player-message"><h2 class="page-title">播放结束</h2><p>'+f.name+(ep?' · '+ep[0]:'')+'</p><div class="actions">'+
    labelButton('重播','arrow.clockwise','replay','primary')+(ep&&playerEpisode+1<episodeLists[playerSeason].length?labelButton('下一集','chevron.right','next'):'')+'</div></div>':
    mode==='buffering'?'<div class="player-message" role="status"><h2 class="subhead">正在缓冲</h2><p>等待媒体数据…</p></div>':
    mode==='error'?'<div class="player-message" role="alert"><h2 class="page-title">无法继续播放</h2><p>与服务器的连接已中断。</p><div class="actions">'+labelButton('重试','arrow.clockwise','reset','primary')+labelButton('关闭播放器',null,'close-player')+'</div></div>':'';
  return '<section class="window player-window" data-state="'+mode+'" aria-label="独立播放器">'+title+
    '<div class="video" style="'+(mode==='fullscreen'?'top:0':'')+'">'+picture(ep?.[3]??f.wide??'tile-'+playerMedia,'video-art')+'</div>'+message+
    (mode==='sync'?'<div class="toast" role="status">'+icon('clock')+'已保存到本机，将在连接恢复后同步</div>':'')+
    (mode==='error'?'':controls)+'</section>';
}

function render({keepScroll = true, keepFocus = true} = {}){
  const offset = keepScroll ? stage.querySelector('.scroll')?.scrollTop ?? 0 : 0;
  const focused = document.activeElement;
  const activeAction = keepFocus && stage.contains(focused) ? focused.dataset.action : null;
  nav.innerHTML = Object.entries(screens).map(([key,label])=>'<button aria-current="'+(page===key)+'" data-action="go:'+key+'">'+label+'</button>').join('');
  if (focused?.dataset.action?.startsWith('go:') && focused.closest('#screens')) {
    Array.from(nav.querySelectorAll('button')).find(b=>b.dataset.action===focused.dataset.action)?.focus();
  }
  state.innerHTML = Object.entries(states[page]).map(([key,label])=>'<option value="'+key+'" '+(mode===key?'selected':'')+'>'+label+'</option>').join('');
  stage.innerHTML = page==='player'?player():browserWindow();
  const searchInput = document.querySelector('#search-input');
  if(searchInput) searchInput.value = searchValue;
  const activeScroll = stage.querySelector('.scroll');
  if(activeScroll) activeScroll.scrollTop = offset;
  if(activeAction) Array.from(stage.querySelectorAll('[data-action]')).find(b=>b.dataset.action===activeAction)?.focus({preventScroll:true});
  scheduleControls();
}
function scheduleControls(){
  clearTimeout(hideTimer);
  const glass = stage.querySelector('.glass');
  if (!glass) return;
  glass.classList.remove('hidden');
  if (!playing || menu || !['normal','playing','fullscreen','bright','opaque','sync'].includes(mode)) return;
  hideTimer = setTimeout(()=>{
    if (!glass.matches(':hover,:focus-within') && !glass.querySelector('input:active')) glass.classList.add('hidden');
  },3000);
}
function resetPreview(pageKey){
  page = pageKey;
  mode = 'normal';
  menu = '';
  searchOpen = false;
  if(page==='movie') media=0;
  if(page==='series'){media=1;season=1;episode=0;}
  if(page==='player'){
    playerMedia=0;
    currentTime=64*60;
    playing=false;
  }
}
function changeMode(nextMode){
  mode = nextMode;
  menu = '';
  searchOpen = false;
  if(page==='series' && ['season','normal'].includes(mode)){season=mode==='season'?2:1;episode=0;}
  if(page==='movie' && mode==='version'){media=0;pendingVersion=version;}
  if(page==='player'){
    playing = mode==='playing' || mode==='sync';
    playerMedia = mode==='ended'?1:0;
    playerSeason=1;
    playerEpisode=0;
    currentTime = mode==='ended'?45*60:mode==='movieEnded'?169*60:64*60;
  }
  render();
  if(mode==='version') stage.querySelector('.sheet input:checked')?.focus();
}
function start(id, ep=null, restart=false){
  const fromSeries = page==='series';
  if(page!=='player'){
    previousLayout = {page,mode,searchOpen,offset:stage.querySelector('.scroll')?.scrollTop??0};
  }
  playerMedia=id;
  playerSeason=fromSeries?season:1;
  playerEpisode=ep??0;
  currentTime= restart || (films[id].series&&(playerEpisode!==0||playerSeason!==1)) ? 0 : (films[id].time??0)*60;
  page='player';
  mode='normal';
  menu='';
  playing=true;
}
function toggleFullscreen(){
  mode = mode==='fullscreen'?'normal':'fullscreen';
  menu='';
}
function handle(action){
  const [name,arg,extra] = action.split(':');
  const id = Number(arg);
  let restoreOffset;
  if(name==='go'){
    previous=null;
    if(arg==='library'){library='电影';filter='全部';sorted=false;}
    resetPreview(arg);
  }
  if(name==='sidebar') collapsed=!collapsed;
  if(name==='library'){
    library=arg;
    filter='全部';
    sorted=false;
    resetPreview('library');
  }
  if(name==='search'){searchOpen=true;menu='';mode='normal';}
  if(name==='detail'){
    previous={page,library,searchOpen,offset:stage.querySelector('.scroll')?.scrollTop??0};
    resetPreview(films[id].series?'series':'movie');
    media=id;
  }
  if(name==='back'){
    const destination=previous??{page:'home',searchOpen:false,offset:0};
    resetPreview(destination.page);
    searchOpen=destination.searchOpen;
    restoreOffset=destination.offset;
  }
  if(name==='version'){pendingVersion=version;mode='version';}
  if(name==='apply-version'){version=pendingVersion;mode='normal';}
  if(name==='reset'||name==='dismiss'){mode='normal';menu='';}
  if(name==='favorite'){if(favorites.has(media)) favorites.delete(media);else favorites.add(media);}
  if(name==='episode'){episode=id;}
  if(name==='menu'){
    if(mode===arg){menu='';mode='normal';}
    else menu=menu===arg?'':arg;
  }
  if(name==='filter'){filter=arg;mode='normal';menu='';}
  if(name==='sort'){sorted=arg==='year';menu='';}
  if(name==='play'||name==='restart') start(id,extra===undefined?null:Number(extra),name==='restart'||['unwatched','watched'].includes(mode));
  if(name==='close-player'){
    const destination=previousLayout??{page:'home',mode:'normal',searchOpen:false,offset:0};
    page=destination.page;
    mode=destination.mode;
    searchOpen=destination.searchOpen;
    playing=false;
    menu='';
    restoreOffset=destination.offset;
  }
  if(name==='toggle'){
    if(['ended','movieEnded'].includes(mode)){mode='normal';currentTime=0;}
    playing=!playing;
  }
  if(name==='volume') volume=!volume;
  if(name==='seek'){
    const max=Number(document.querySelector('#timeline')?.max??0);
    currentTime=Math.max(0,Math.min(max,currentTime+id));
  }
  if(name==='audio'||name==='subtitles'){
    if(name==='audio') audio=id;
    if(name==='subtitles') subtitles=id;
    menu='';if(mode===name)mode='normal';
  }
  if(name==='fullscreen')toggleFullscreen();
  if(name==='replay'||name==='next'){
    if(name==='next')playerEpisode+=1;
    currentTime=0;playing=true;mode='normal';
  }
  render({keepScroll:!['go','detail','library','search'].includes(name)});
  if(restoreOffset !== undefined && stage.querySelector('.scroll')) stage.querySelector('.scroll').scrollTop=restoreOffset;
  if(name==='search') document.querySelector('#search-input')?.focus();
  if(name==='version') stage.querySelector('.sheet input:checked')?.focus();
}
document.addEventListener('click',event=>{
  const target = event.target.closest('[data-action]');
  if(target){handle(target.dataset.action);return;}
  if(!event.target.closest('.video') || event.detail!==1) return;
  clickTimer=setTimeout(()=>handle('toggle'),330);
});
stage.addEventListener('dblclick',event=>{
  if(!event.target.closest('.video'))return;
  clearTimeout(clickTimer);
  handle('fullscreen');
});
stage.addEventListener('pointermove',event=>{
  if(event.target.closest('.player-window'))scheduleControls();
});
stage.addEventListener('pointerout',event=>{
  if(event.target.closest('.glass') && !event.relatedTarget?.closest?.('.glass')) scheduleControls();
});
stage.addEventListener('focusout',event=>{
  if(event.target.closest('.glass')) scheduleControls();
});
state.addEventListener('change',()=>changeMode(state.value));
stage.addEventListener('change',event=>{
  if(event.target.id==='seasons'){season=Number(event.target.value);episode=0;mode='normal';render();document.querySelector('#seasons')?.focus();}
  if(event.target.name==='version')pendingVersion=event.target.value;
});
stage.addEventListener('input',event=>{
  if(event.target.id==='search-input'){
    searchValue=event.target.value.trim();
    const html=document.createElement('div');
    html.innerHTML=search();
    document.querySelector('#search-results').replaceWith(html.querySelector('#search-results'));
  }
  if(event.target.id==='timeline'){
    currentTime=Number(event.target.value);
    const max=Number(event.target.max);
    const percent=currentTime/max*100;
    event.target.style.setProperty('--played',percent+'%');
    event.target.style.setProperty('--buffer',Math.min(100,percent+14)+'%');
    document.querySelector('#played-time').textContent=ticks(currentTime);
    document.querySelector('#remaining-time').textContent='−'+ticks(max-currentTime);
  }
});
document.addEventListener('keydown',event=>{
  if((event.metaKey||event.ctrlKey)&&event.key.toLowerCase()==='f'&&page!=='player'){event.preventDefault();handle('search');return;}
  if(event.key==='Escape'){
    if(menu||['version','audio','subtitles','diagnostic'].includes(mode)){handle('dismiss');return;}
    if(mode==='fullscreen'){handle('fullscreen');return;}
    if(searchOpen){searchOpen=false;render();return;}
  }
  if(page!=='player'||event.target.closest('input,select,textarea,button'))return;
  const binding = { ' ':'toggle','f':'fullscreen','m':'volume','ArrowLeft':'seek:'+(event.shiftKey?-30:-5),'ArrowRight':'seek:'+(event.shiftKey?30:5) };
  const action = event.metaKey&&event.key==='i'?'menu:diagnostic':binding[event.key];
  if(action){event.preventDefault();handle(action);}
});
render();
