// Only public Pages assets. Never store reports, external requests or arbitrary URLs.
importScripts('precache.js');
const prefix='osintech-fcc-model-check-';
const cacheName=prefix+self.preCache.version;
const urls=self.preCache.files.map(name=>new URL(name,self.registration.scope).href);
self.addEventListener('install',event=>event.waitUntil(
  caches.open(cacheName).then(cache=>cache.addAll(urls.map(url=>new Request(url,{cache:'reload'}))))
));
self.addEventListener('activate',event=>event.waitUntil(
  caches.keys().then(keys=>Promise.all(keys.filter(k=>k.startsWith(prefix)&&k!==cacheName).map(k=>caches.delete(k))))
));
self.addEventListener('fetch',event=>{
  if(event.request.method!=='GET') return;
  const url=new URL(event.request.url);
  url.search='';
  url.hash='';
  if(url.href===self.registration.scope) url.pathname+='index.html';
  if(!urls.includes(url.href)) return;
  event.respondWith(fetch(event.request).catch(()=>caches.open(cacheName).then(c=>c.match(url.href))));
});
