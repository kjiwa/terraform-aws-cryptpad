// The suite bar and app switcher, from suite.json.
define([
    '/api/config',
    '/common/hyperscript.js',
    'json!/customize/suite.json',
    'less!/customize/suite.less',
], function (Config, h, Suite) {
    // The apps run on the sandbox origin; the main origin names this app.
    var host = new URL(Config.httpUnsafeOrigin || window.location.origin).host;
    var path = function (app) { return new URL(app.url).pathname; };
    var here = Suite.apps.filter(function (app) { return new URL(app.url).host === host; });
    // Apps may share this host. The longest path over the page names it; a page
    // under none belongs to the documents, which the suite lists at /login/ or /drive/.
    var current = here.filter(function (app) { return window.location.pathname.indexOf(path(app)) === 0; })
        .sort(function (a, b) { return path(b).length - path(a).length; })[0] ||
        here.filter(function (app) { return /^\/(login|drive)\//.test(path(app)); })[0];
    var links = [{ name: 'Home', url: Suite.url }].concat(Suite.apps.map(function (app) {
        return { name: app.name, url: app.url, current: app === current };
    }));

    // A link followed inside the sandbox frame would load there, so an app
    // passes its common object and the outer window navigates.
    var navigate = function (common, url) {
        return function (e) {
            e.preventDefault();
            if (e.ctrlKey || e.metaKey) { return void common.openURL(url); }
            common.gotoURL(url);
        };
    };

    var option = function (link, common) {
        var attributes = { href: link.url };
        if (link.current) { attributes['aria-current'] = 'page'; }
        return {
            tag: 'a',
            attributes: attributes,
            content: link.name,
            action: function (e) {
                navigate(common, link.url)(e);
                return true;
            },
        };
    };

    // The toolbar's own dropdown, so the menu keeps CryptPad's keyboard and focus handling.
    var switcher = function (common, UIElements) {
        var name = current ? current.name : 'Apps';
        var nav = UIElements.createDropdown({
            container: h('nav.suite-switcher.cp-dropdown-container', { 'aria-label': 'Switch app' }),
            buttonCls: 'suite-switch',
            text: name,
            options: links.map(function (link) { return option(link, common); }),
        })[0];
        // A buttonTitle would also show as a tooltip; the name alone is wanted.
        var button = nav.querySelector('button.suite-switch');
        button.removeAttribute('title');
        button.setAttribute('aria-label', name + ', switch app');
        return nav;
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
        return h('header.suite-bar', home());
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
