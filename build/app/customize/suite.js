// The suite bar and app switcher, from suite.json.
define([
    '/api/config',
    '/common/hyperscript.js',
    'json!/customize/suite.json',
    'less!/customize/suite.less',
], function (Config, h, Suite) {
    // The apps run on the sandbox origin; the main origin names this app.
    var host = new URL(Config.httpUnsafeOrigin || window.location.origin).host;
    var links = [{ name: 'Home', url: Suite.url }].concat(Suite.apps.map(function (app) {
        return { name: app.name, url: app.url, current: new URL(app.url).host === host };
    }));
    var current = links.filter(function (link) { return link.current; })[0];

    // A link followed inside the sandbox frame would load there, so an app
    // passes its common object and the outer window navigates.
    var navigate = function (common, url) {
        return function (e) {
            e.preventDefault();
            if (e.ctrlKey || e.metaKey) { return void common.openURL(url); }
            common.gotoURL(url);
        };
    };

    var anchor = function (cls, link, common) {
        var attributes = { href: link.url };
        if (link.current) { attributes['aria-current'] = 'page'; }
        var a = h('a.' + cls, attributes, h('span', link.name));
        if (common) { a.addEventListener('click', navigate(common, link.url)); }
        return a;
    };

    var list = function (selector, cls, common) {
        return h(selector, links.map(function (link) {
            return h('li', anchor(cls, link, common));
        }));
    };

    var switcher = function (common) {
        return h('nav.suite-switcher', { 'aria-label': 'Apps' }, [
            list('ul.suite-links', 'suite-navlink', common),
            h('details.suite-menu', [
                h('summary', h('span', current ? current.name : 'Apps')),
                list('ul.suite-menu-list', 'suite-menu-item', common),
            ]),
        ]);
    };

    var home = function (common) {
        var mark = h('img.suite-mark', {
            src: '/customize/CryptPad_logo.svg?' + Config.requireConf.urlArgs,
            alt: '',
        });
        var a = h('a.suite-home', { href: Suite.url }, [mark, h('span.suite-name', Suite.name)]);
        if (common) { a.addEventListener('click', navigate(common, Suite.url)); }
        return a;
    };

    var bar = function () {
        return h('header.suite-bar', [home(), switcher()]);
    };

    return {
        bar: bar,
        home: home,
        switcher: switcher,
        name: Suite.name,
        url: Suite.url,
        signOutUrl: Suite.url + '#/sign-out',
    };
});
