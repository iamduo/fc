const $ = selector => document.querySelector(selector);
const chapters = [
  ['Overview', 'From light', 'to <em>print.</em>',
    $('#caption').textContent, $('#model').getAttribute('aria-label')],
  ['Spectrum', 'Reading', '<em>light.</em>',
    'Each pixel starts as three RGB values. Many spectra could produce them. Film Computer estimates one under daylight at 81 wavelengths.',
    'Light fans out from the source into 81 bands from 380 to 780 nanometers.'],
  ['Emulsion', 'Three color', '<em>records.</em>',
    'Portra 400 responds to blue, green and red light in overlapping bands. Scattered light spreads to nearby pixels. Pick a record to isolate it.',
    'Three separated layers show the blue, green and red records of the photograph.'],
  ['Negative', 'Building', '<em>density.</em>',
    'Blue exposure builds yellow dye, green builds magenta and red builds cyan. More light makes a denser negative. Grain varies that density across the frame.',
    'Yellow, magenta and cyan dye layers merge into an orange-masked negative.'],
  ['Enlarger', 'Through', '<em>the film.</em>',
    'A filtered lamp shines through the negative onto Endura paper. Raise film exposure to build more dye. Less light reaches the paper, leaving a brighter print.',
    'Warm light passes through the negative to the photographic paper below.'],
  ['Print', 'The final', '<em>print.</em>',
    'Film Computer models the paper under D50 daylight and converts the result to sRGB. A saved recipe can replay the edit on the original.',
    'A sliding boundary compares the rendered print on the left with the original on the right.']
];
const reduce = matchMedia('(prefers-reduced-motion: reduce)');
const play = $('#play'), model = $('#model'), scrub = $('#scrub');
const detail = [...$('.detail').children];
let time = 0, chapter = -1, playing = !reduce.matches, ready = false;
let playbackRate = 1, then = 0, request = 0, lastSecond = -1, drag = null;
let turn = 0, pitch = 0;
let manual = '';
const control = {record:-1, ev:0, wavelength:550, separation:100, compare:0};
const pad = n => String(n).padStart(2,'0');
const clamp = n => Math.min(1,Math.max(0,n));
const ease = n => .5-.5*Math.cos(clamp(n)*Math.PI);
const nav = chapters.map(([name],i)=>{
  const button = document.createElement('button');
  button.innerHTML = '<span>'+pad(i+1)+'</span>'+name;
  button.setAttribute('aria-label',name);
  button.title = name;
  button.onclick = () => seek(i*10);
  $('nav').append(button);
  return button;
});

function select(group,value) {
  for (const button of $(group).children) {
    button.setAttribute('aria-pressed',Number(button.dataset.index)===value);
  }
}

function showChapter(index) {
  const [name,first,second,caption,description] = chapters[index];
  $('#count').textContent = pad(index+1)+' / 06';
  $('#name').textContent = name;
  $('h1').innerHTML = first+' <br>'+second;
  $('#caption').textContent = caption;
  model.setAttribute('aria-label',description);
  detail.forEach((el,i)=>{
    el.hidden = i!==index;
    nav[i].setAttribute('aria-current',i===index);
    nav[i].style.setProperty('--fill',i<index ? 1 : 0);
  });
  if (chapter!==-1 && !reduce.matches) {
    $('#copy').animate([{opacity:.2,transform:'translateY(8px)'},{opacity:1,transform:'none'}],
      {duration:450,easing:'ease-out'});
  }
  chapter = index;
}

function refresh() {
  if (!request) request = requestAnimationFrame(frame);
}

function frame(now) {
  request = 0;
  if (!ready || document.hidden) return;
  if (then && playing && !drag) time = (time+(now-then)*.001*playbackRate)%60;
  then = now;
  const index = Math.floor(time/10);
  if (chapter!==index) showChapter(index);
  const second = Math.floor(time);
  if (lastSecond!==second) {
    $('time').textContent = '00:'+pad(second);
    scrub.setAttribute('aria-valuetext',chapters[index][0]+', '+second+' seconds');
    lastSecond = second;
  }
  if (Math.abs(Number(scrub.value)-time)>.005) scrub.value = time;
  nav[index].style.setProperty('--fill',time/10-index);
  const t = time%10;
  // Draw an automatic demonstration before giving the same controls to the viewer.
  for (const [id,value,suffix] of [
    ['wavelength',380+5*Math.round(80*ease((t-.2)/7.7)),' nm'],
    ['separation',Math.round(100*(1-ease((t-1.7)/4.3))),'%'],
    ['compare',Math.round(100*(1-ease((t-1)/2.6)*(1-ease((t-4.4)/2.7)))),'%']
  ]) {
    const input = $('#'+id);
    if (manual!==id) control[id] = value;
    if (input.parentElement.hidden) continue;
    const display = control[id]+suffix;
    if (Number(input.value)!==control[id]) input.value = control[id];
    if (input.getAttribute('aria-valuetext')!==display) {
      input.setAttribute('aria-valuetext',display);
      const out = input.parentElement.querySelector('output');
      if (out) out.textContent = display;
    }
  }
  scene.draw(time,control,turn,pitch);
  sound.update(time,playing && !drag);
  if (playing && !drag) refresh();
}

function toggle(value) {
  playing = value;
  if (playing) resetDemo();
  play.setAttribute('aria-label',playing?'Pause':'Play');
  then = 0;
  sound.update(time,playing);
  refresh();
}

function resetDemo() {
  manual = '';
  control.record = -1;
  select('#layers',-1);
}

function seek(seconds) {
  time = (seconds+60)%60;
  then = 0;
  resetDemo();
  refresh();
}

play.onclick = () => toggle(!playing);
$('#prev').onclick = () => seek((chapter-1)*10);
$('#next').onclick = () => seek((chapter+1)*10);
$('#speed').onclick = event => {
  playbackRate = ({1:1.5,1.5:2,2:.5,.5:1})[playbackRate];
  event.currentTarget.textContent = playbackRate+'×';
};
scrub.oninput = () => {
  toggle(false);
  seek(Number(scrub.value));
};
for (const input of document.querySelectorAll('.detail input')) {
  input.oninput = () => {
    toggle(false);
    manual = input.id;
    control[input.id] = Number(input.value);
  };
}
for (const button of $('#layers').children) {
  button.onclick = () => {
    toggle(false);
    const record = Number(button.dataset.index);
    control.record = control.record===record ? -1 : record;
    select('#layers',control.record);
  };
}
for (const button of $('#exposures').children) {
  button.onclick = () => {
    toggle(false);
    control.ev = Number(button.dataset.index);
    select('#exposures',control.ev);
  };
}

function resetView() {
  turn = pitch = 0;
  $('#reset').hidden = true;
  refresh();
}
$('#reset').onclick = resetView;
model.onpointerdown = e => {
  if (e.button!==0 || drag) return;
  model.setPointerCapture(e.pointerId);
  drag = {id:e.pointerId, x:e.clientX, y:e.clientY, turn, pitch};
  refresh();
};
model.onpointermove = e => {
  if (drag?.id!==e.pointerId) return;
  turn = drag.turn+125*(e.clientX-drag.x)/model.clientWidth;
  pitch = Math.max(-55,Math.min(62,drag.pitch+110*(e.clientY-drag.y)/model.clientHeight));
  $('#reset').hidden = false;
  refresh();
};
model.onlostpointercapture = e => {
  if (drag?.id===e.pointerId) {
    drag = null;
    then = 0;
    refresh();
  }
};

const dialog = $('dialog');
let resume = false;
$('#stock').onclick = $('#about').onclick = () => {
  resume = playing;
  toggle(false);
  dialog.showModal();
};
dialog.onclose = () => toggle(resume);
dialog.onclick = event => {
  if (event.target!==dialog) return;
  const r = dialog.getBoundingClientRect();
  if (event.clientX<r.left || event.clientX>r.right || event.clientY<r.top || event.clientY>r.bottom) dialog.close();
};

const audio = $('#audio');
audio.onclick = async () => {
  if (audio.getAttribute('aria-pressed')==='true') {
    sound.mute();
    audio.setAttribute('aria-pressed',false);
    audio.lastElementChild.textContent = 'Sound off';
  } else {
    audio.disabled = true;
    const active = await sound.enable();
    audio.setAttribute('aria-pressed',active);
    audio.lastElementChild.textContent = active ? 'Sound on' : 'Audio unavailable';
    audio.disabled = !active;
    sound.update(time,playing);
  }
};

const expand = $('#expand');
expand.hidden = !(document.fullscreenEnabled || document.webkitFullscreenEnabled);
expand.onclick = async () => {
  const root = document.documentElement;
  try {
    if (document.fullscreenElement || document.webkitFullscreenElement) {
      await (document.exitFullscreen || document.webkitExitFullscreen).call(document);
    } else {
      await (root.requestFullscreen || root.webkitRequestFullscreen).call(root);
    }
  } catch {
    expand.title = 'Full screen unavailable in this browser';
  }
};
function updateExpand() {
  const full = document.fullscreenElement || document.webkitFullscreenElement;
  expand.setAttribute('aria-label',full?'Exit full screen':'Enter full screen');
  expand.querySelector('path').setAttribute('d',full
    ? 'M4 9h5V4m6 0v5h5m0 6h-5v5M9 20v-5H4'
    : 'M4 9V4h5m6 0h5v5m0 6v5h-5M9 20H4v-5');
}
document.addEventListener('fullscreenchange',updateExpand);
document.addEventListener('webkitfullscreenchange',updateExpand);
document.addEventListener('keydown',event=>{
  if (dialog.open || event.altKey || event.metaKey || event.ctrlKey) return;
  if (event.code==='Space' && event.target.tagName!=='BUTTON') {
    event.preventDefault();
    toggle(!playing);
  } else if (event.target.tagName!=='INPUT') {
    if (event.key==='ArrowRight') $('#next').click();
    if (event.key==='ArrowLeft') $('#prev').click();
  }
});
document.addEventListener('visibilitychange',()=>{
  then = 0;
  sound.update(time,playing);
  if (!document.hidden) refresh();
});
reduce.addEventListener('change',()=>{ if (reduce.matches) toggle(false); });
new ResizeObserver(()=>{
  scene.resize();
  refresh();
}).observe(model);

scene.init().then(()=>{
  ready = true;
  toggle(playing);
}).catch(error=>{
  $('#error').hidden = false;
  $('#error').textContent = 'The tour could not load. Keep all the files in the light-path folder together and reopen index.html.';
  console.error(error);
});
