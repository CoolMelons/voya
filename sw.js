const V='voya-v57';const SHELL=['./','./index.html','./manifest.json','./icon-192.png','./icon-512.png','./icon.svg','./apple-touch-icon.png','./icon-maskable-512.png'];
const TILE='voya-tiles',MAXT=1500;
self.addEventListener('install',e=>{e.waitUntil(caches.open(V).then(c=>c.addAll(SHELL)).then(()=>self.skipWaiting()))});
self.addEventListener('activate',e=>{e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k!==V&&k!==TILE).map(k=>caches.delete(k)))).then(()=>self.clients.claim()))});
async function trim(){const c=await caches.open(TILE);const ks=await c.keys();if(ks.length>MAXT)for(const k of ks.slice(0,ks.length-MAXT))await c.delete(k)}
self.addEventListener('fetch',e=>{const u=new URL(e.request.url);if(e.request.method!=='GET')return;
  if(u.hostname==='tile.openstreetmap.org'||u.hostname.endsWith('is.autonavi.com')||u.hostname.endsWith('wikimedia.org')){e.respondWith(caches.open(TILE).then(async c=>{const hit=await c.match(e.request);const net=fetch(e.request).then(r=>{if(r.ok){c.put(e.request,r.clone());trim()}return r}).catch(()=>hit);return hit||net}));return}
  if(u.hostname==='api.anthropic.com'||u.hostname.includes('er-api')||u.hostname.includes('frankfurter'))return;
  if(u.origin===location.origin&&u.pathname.includes('/fonts/')){e.respondWith(caches.open(V).then(async c=>{const hit=await c.match(e.request);if(hit)return hit;const r=await fetch(e.request);if(r.ok)c.put(e.request,r.clone());return r}));return}
  if(u.origin===location.origin){e.respondWith(fetch(u.href,{cache:'no-cache',credentials:'same-origin'}).then(r=>{if(r.ok){const c=r.clone();caches.open(V).then(x=>x.put(e.request,c))}return r}).catch(()=>caches.match(e.request,{ignoreSearch:true}).then(h=>h||caches.match('./index.html'))));return}
  if(u.hostname==='cdnjs.cloudflare.com'||u.hostname.includes('fonts.g')){e.respondWith(caches.open(V).then(async c=>{const hit=await c.match(e.request);const net=fetch(e.request).then(r=>{if(r.ok)c.put(e.request,r.clone());return r}).catch(()=>hit);return hit||net}))}
});
