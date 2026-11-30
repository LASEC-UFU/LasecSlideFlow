const fs = require('fs');
const https = require('https');
const path = require('path');
const devCerts = require('office-addin-dev-certs');

const root = __dirname;
const contentTypes = {
  '.css': 'text/css; charset=utf-8',
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.png': 'image/png',
};

async function main() {
  const options = await devCerts.getHttpsServerOptions();
  https.createServer(options, (request, response) => {
    let requestPath;
    try {
      requestPath = decodeURIComponent(new URL(request.url, 'https://localhost').pathname);
    } catch (_) {
      response.writeHead(400).end('Invalid URL');
      return;
    }
    if (requestPath === '/') requestPath = '/taskpane.html';
    const filePath = path.resolve(root, `.${requestPath}`);
    if (!filePath.startsWith(`${root}${path.sep}`)) {
      response.writeHead(403).end('Forbidden');
      return;
    }
    fs.readFile(filePath, (error, contents) => {
      if (error) {
        response.writeHead(404).end('Not found');
        return;
      }
      response.writeHead(200, { 'Content-Type': contentTypes[path.extname(filePath)] || 'application/octet-stream' });
      response.end(contents);
    });
  }).listen(3000, 'localhost', () => {
    console.log('LasecSlideFlow PowerPoint add-in: https://localhost:3000/taskpane.html');
    console.log('No PowerPoint: in the app, use Insert > My Add-ins > Upload My Add-in and select manifest.xml.');
  });
}

main().catch((error) => {
  console.error('Could not prepare the HTTPS development certificate:', error);
  process.exitCode = 1;
});
