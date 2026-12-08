// The not-found page: the suite bar above a gate card.
define([
    '/api/config',
    '/common/hyperscript.js',
    '/customize/messages.js',
    '/customize/suite.js',
], function (Config, h, Messages, Suite) {
    var drive = new URL('/drive/', Config.httpUnsafeOrigin || window.location.origin).href;

    document.title = 'Page not found - ' + Suite.name;
    document.body.classList.add('suite-page');
    document.body.appendChild(Suite.bar());
    document.body.appendChild(h('main', h('section.gate', h('div.gate-body', [
        h('h1', 'Page not found'),
        h('p.lede', Messages.four04_pageNotFound),
        h('a.button.primary', { href: drive }, Messages.header_logoTitle),
        h('p.gate-note', h('a', { href: Suite.url }, 'Back to ' + Suite.name)),
    ]))));
});
