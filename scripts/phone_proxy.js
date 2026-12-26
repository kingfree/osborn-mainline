const net = require('net');
const server = net.createServer(client => {
  let buf = Buffer.alloc(0), phase = 0;
  client.on('error', () => {});
  client.on('data', chunk => {
    if (phase === 2) return; // pipe handles
    if (phase === 1) { return; }
    buf = Buffer.concat([buf, chunk]);
    const idx = buf.indexOf('\r\n\r\n');
    if (idx < 0) return;
    const head = buf.slice(0, idx).toString('latin1');
    const rest = buf.slice(idx + 4);
    const [method, target, ver] = head.split('\r\n')[0].split(' ');
    client.pause();
    const connectUp = (host, port, firstLine) => {
      const upstream = net.connect(port, host, () => {
        if (method === 'CONNECT') client.write('HTTP/1.1 200 Connection Established\r\n\r\n');
        else upstream.write(firstLine + '\r\n' + head.slice(head.indexOf('\r\n') + 2) + '\r\n\r\n');
        if (rest.length) upstream.write(rest);
        phase = 2;
        upstream.pipe(client); client.pipe(upstream);
        client.resume();
      });
      upstream.on('error', () => { try { client.destroy(); } catch(e){} });
    };
    try {
      if (method === 'CONNECT') {
        let host, port = 443;
        if (target.startsWith('[')) { const m = target.match(/^\[([^\]]+)\](?::(\d+))?$/); host = m[1]; port = m[2] ? Number(m[2]) : 443; }
        else { const i = target.lastIndexOf(':'); if (i > 0) { host = target.slice(0, i); port = Number(target.slice(i + 1)); } else host = target; }
        connectUp(host, port, null);
      } else {
        const u = new URL(target);
        const port = Number(u.port || (u.protocol === 'https:' ? 443 : 80));
        connectUp(u.hostname, port, method + ' ' + (u.pathname || '/') + (u.search || '') + ' ' + (ver || 'HTTP/1.1'));
      }
    } catch (e) { try { client.destroy(); } catch(_){} }
  });
});
server.listen(3128, '172.16.42.2', () => console.log('proxy listening on 172.16.42.2:3128'));
