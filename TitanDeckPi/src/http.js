// One HTTP request, with a hard time limit and a connection of its own. Never
// retried and never reused: a request that might have reached the desk is
// not sent again behind your back.
import http from 'node:http';

const MAX_BODY = 20_000_000;

/** Resolves {status, body} for any answer. Rejects when there's none
 * (`error.code` is ETIMEDOUT for a time-out). */
export function request(url, { method = 'GET', headers = {}, body = null, timeout = 800 } = {}) {
  return new Promise((resolve, reject) => {
    const data = body == null ? null : Buffer.from(JSON.stringify(body));
    const req = http.request(url, {
      method, agent: false,
      headers: { ...headers, ...(data ? { 'Content-Type': 'application/json', 'Content-Length': data.length } : {}) },
    }, (res) => {
      const chunks = [];
      let size = 0;
      res.on('data', (chunk) => {
        size += chunk.length;
        if (size > MAX_BODY) req.destroy(new Error('The answer was far too big.'));
        else chunks.push(chunk);
      });
      res.on('end', () => { clearTimeout(timer); resolve({ status: res.statusCode, body: Buffer.concat(chunks).toString('utf8') }); });
      res.on('error', fail);
    });
    const fail = (error) => { clearTimeout(timer); reject(error); };
    const timer = setTimeout(() => req.destroy(Object.assign(new Error("It didn't answer in time."), { code: 'ETIMEDOUT' })), timeout);
    req.on('error', fail);
    req.end(data);
  });
}
