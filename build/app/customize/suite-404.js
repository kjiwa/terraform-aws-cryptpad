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
    document.body.appendChild(h('main.suite-main', h('section.suite-gate', [
        h('h1', 'Page not found'),
        h('p.suite-lede', Messages.four04_pageNotFound),
        h('a.suite-primary', { href: drive }, Messages.header_logoTitle),
        h('p.suite-note', h('a', { href: Suite.url }, 'Back to ' + Suite.name)),
    ])));
});
