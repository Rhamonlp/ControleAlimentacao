/* Parex · Controle de alimentação: guarda o app no celular para abrir sem internet.
   Abre sempre o que está salvo e busca a versão nova em segundo plano. */
var CACHE = 'parex-app-5';
var ARQUIVOS = ['/', '/manifest.webmanifest', '/icon-192.png', '/icon-512.png',
  'https://cdnjs.cloudflare.com/ajax/libs/jsQR/1.4.0/jsQR.min.js',
  'https://cdnjs.cloudflare.com/ajax/libs/qrcode-generator/1.4.4/qrcode.min.js'];

self.addEventListener('install', function(e){
  e.waitUntil(caches.open(CACHE).then(function(c){
    return Promise.all(ARQUIVOS.map(function(u){
      var externo = u.indexOf('http') === 0;
      return fetch(new Request(u, { mode: externo ? 'no-cors' : 'same-origin', cache: 'reload' }))
        .then(function(r){ if (externo || r.ok) return c.put(u, r); }).catch(function(){});
    }));
  }).then(function(){ return self.skipWaiting(); }));
});

self.addEventListener('activate', function(e){
  e.waitUntil(caches.keys().then(function(ks){
    return Promise.all(ks.filter(function(k){ return k !== CACHE && k !== 'parex-fotos'; }).map(function(k){ return caches.delete(k); }));
  }).then(function(){ return self.clients.claim(); }));
});

function avisar(){
  self.clients.matchAll({ type: 'window' }).then(function(cs){ cs.forEach(function(c){ c.postMessage('nova-versao'); }); });
}

self.addEventListener('fetch', function(e){
  var req = e.request, url = new URL(req.url);
  if (req.method !== 'GET') return;
  /* o banco (Supabase) nunca passa por aqui */
  if (url.origin !== self.location.origin && url.hostname !== 'cdnjs.cloudflare.com') return;
  var pagina = req.mode === 'navigate';
  var chave = pagina ? '/' : req;
  e.respondWith(caches.open(CACHE).then(function(c){
    return c.match(chave, { ignoreSearch: true }).then(function(salvo){
      var rede = fetch(req, pagina ? { cache: 'no-store' } : undefined).then(function(r){
        if (r && (r.ok || r.type === 'opaque')) {
          var copia = r.clone();
          if (pagina && salvo) {
            Promise.all([salvo.clone().text(), r.clone().text()]).then(function(t){ if (t[0] !== t[1]) avisar(); });
          }
          c.put(chave, copia);
        }
        return r;
      });
      if (salvo) { e.waitUntil(rede.catch(function(){})); return salvo; }
      return rede;
    });
  }));
});
