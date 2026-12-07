// HOST and HOME_URL are prepended by home_redirect.tf.
var PAGES = ['/', '/index.html', '/features.html', '/contact.html'];

function handler(event) {
    var request = event.request;
    var host = request.headers.host;
    var accept = request.headers.accept;
    // Only a browser asks for HTML. The uptime probe follows redirects, so
    // sending it away would report the home page's health as CryptPad's.
    if (host && host.value === HOST && PAGES.indexOf(request.uri) !== -1 &&
        accept && accept.value.indexOf('text/html') !== -1) {
        return {
            statusCode: 302,
            statusDescription: 'Found',
            headers: { location: { value: HOME_URL } },
        };
    }
    return request;
}
