// Shell configuration for the status page. CryptPad keeps no token the page
// could present, so the page shows the public reliability view only.
window.STATUS_CONFIG = {
  pathPrefix: '/_status',
  title: 'Documents status',
  authHeader: 'X-Status-Token',
  getToken: function () {
    return null;
  },
  signInUrl: '/login/',
  disabledPanels: [],
};
