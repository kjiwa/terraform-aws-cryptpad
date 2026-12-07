import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const source = readFileSync(new URL('../../modules/edge/functions/home-redirect.js', import.meta.url), 'utf8');
const handler = new Function('HOST', 'HOME_URL', `${source}\nreturn handler;`)('docs.example.com', 'https://example.com/');

const browser = 'text/html,application/xhtml+xml,*/*;q=0.8';
const respond = (uri, { host = 'docs.example.com', accept = browser } = {}) => {
    const headers = { host: { value: host } };
    if (accept !== null) { headers.accept = { value: accept }; }
    return handler({ request: { uri, headers } });
};

test('a browser on the root and the information pages goes home', () => {
    for (const uri of ['/', '/index.html', '/features.html', '/contact.html']) {
        const response = respond(uri);
        assert.equal(response.statusCode, 302, uri);
        assert.equal(response.headers.location.value, 'https://example.com/');
    }
});

test('application paths are never redirected', () => {
    for (const uri of ['/login/', '/drive/', '/api/config', '/customize/suite.js', '/404.html', '/500.html', '/down.html', '/_status/', '/pad/']) {
        assert.equal(respond(uri).uri, uri);
    }
});

test('the sandbox host is never redirected', () => {
    assert.equal(respond('/', { host: 'docs-sandbox.example.com' }).uri, '/');
});

test('a client that asks for no HTML, such as the uptime probe, reaches CryptPad', () => {
    for (const accept of [null, '*/*']) {
        assert.equal(respond('/', { accept }).uri, '/');
    }
});
