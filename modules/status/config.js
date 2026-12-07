// Shell configuration for the status page. CryptPad keeps no token the page
// could present, so there is no sign-in link and the page shows the public
// reliability view only.
window.STATUS_CONFIG = {
  pathPrefix: '/_status',
  title: 'Documents status',
  authHeader: 'X-Status-Token',
  getToken: function () {
    return null;
  },
  signInUrl: null,
  disabledPanels: [],
};
