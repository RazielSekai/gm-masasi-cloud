'use strict';

const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const { spawn } = require('node:child_process');

const HOST = '127.0.0.1';
const PORT = 8000;
const HTML_FILE = path.join(__dirname, 'GM_Masasi_A16_35_0_S02.html');

if (!fs.existsSync(HTML_FILE)) {
  console.error('GM Masası arayüz dosyası bulunamadı: ' + HTML_FILE);
  process.exit(1);
}

const server = http.createServer((req, res) => {
  const pathname = new URL(req.url || '/', 'http://' + HOST + ':' + PORT).pathname;
  if (pathname !== '/' && pathname !== '/index.html' &&
      pathname !== '/GM_Masasi_A16_35_0_S02.html') {
    res.writeHead(404, { 'content-type': 'text/plain; charset=utf-8' });
    res.end('Not found');
    return;
  }

  res.writeHead(200, {
    'content-type': 'text/html; charset=utf-8',
    'cache-control': 'no-store',
    'x-content-type-options': 'nosniff'
  });
  fs.createReadStream(HTML_FILE).pipe(res);
});

server.on('error', (err) => {
  console.error('Yerel sunucu başlatılamadı:', err.message);
  if (err.code === 'EADDRINUSE') {
    console.error('8000 portu kullanımda. Diğer GM Masası yerel sunucusunu kapatıp yeniden deneyin.');
  }
  process.exitCode = 1;
});

server.listen(PORT, HOST, () => {
  const url = 'http://' + HOST + ':' + PORT + '/?efeTest=1';
  console.log('GM Masası NPC test arayüzü hazır: ' + url);
  console.log('Bu pencereyi oyun sırasında açık bırakın. Durdurmak için Ctrl+C.');
  if (process.platform === 'win32') {
    const opener = spawn('cmd.exe', ['/c', 'start', '', url], {
      detached: true,
      stdio: 'ignore',
      windowsHide: true
    });
    opener.unref();
  }
});
