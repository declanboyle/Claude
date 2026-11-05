/* CleanFrame device adapter for Android TV / Google TV (e.g. Sony Bravia).
   Same window.FrameDevice interface as the upstream Tizen adapter, backed by the
   CleanFrameAndroid bridge that the wrapper app injects into the WebView. */
(function () {
  'use strict';
  /* Android package names per CleanFrame brand. The first installed one wins. */
  var PACKAGES = {
    stremio: ['com.stremio.one'],
    netflix: ['com.netflix.ninja'],
    disneyplus: ['com.disney.disneyplus'],
    youtube: ['com.google.android.youtube.tv', 'com.google.android.youtube.googletv'],
    appletv: ['com.apple.atve.androidtv.appletv'],
    primevideo: ['com.amazon.amazonvideo.livingroom'],
    abciview: ['au.net.abc.iview', 'au.net.abc.iview.tv'],
    sbs: ['com.sbs.ondemand.tv', 'com.sbs.ondemand.android'],
    applemusic: ['com.apple.android.music'],
    spotify: ['com.spotify.tv.android'],
    hbomax: ['com.wbd.stream', 'com.hbo.hbonow'],
    tubi: ['com.tubitv']
  };
  /* Upstream stores Tizen IDs for the built-in apps; translate them. */
  var TIZEN = {
    'IkWsFHtOY9.Stremio': 'stremio', 'org.tizen.netflix-app': 'netflix', 'MCmYXNxgcu.DisneyPlus': 'disneyplus',
    '9Ur5IzDKqV.TizenYouTube': 'youtube', 'com.samsung.tv.aria-video': 'appletv', 'org.tizen.primevideo': 'primevideo',
    'mWK87Xghap.ABCiview': 'abciview', 'OyE7OuxlUi.SBSOnDemand': 'sbs', 'org.tizen.apple.apple-music': 'applemusic'
  };
  var ORDER = ['stremio', 'netflix', 'disneyplus', 'youtube', 'appletv', 'primevideo', 'abciview', 'sbs', 'applemusic'];
  var BRAND_OF = {};
  Object.keys(PACKAGES).forEach(function (brand) { PACKAGES[brand].forEach(function (p) { BRAND_OF[p] = brand; }); });
  var HIDDEN = /^(?:com\.google\.android\.(?:tvlauncher|leanbacklauncher|apps\.tv\.launcherx|tungsten\.setupwraith)|com\.cleanframe\.tv)$/;

  function bridge() { return window.CleanFrameAndroid; }
  function unavailable(done) {
    done({ message: 'Open CleanFrame on the TV to use this control.', detail: 'The web preview cannot control the TV.' });
  }
  function result(done, error, value) {
    if (error) done({ message: 'The TV could not open this screen.', detail: error });
    else done(null, value);
  }

  /* Async bridge calls: Java answers through window.__cfReply(token, json). */
  var pending = {}, seq = 0;
  window.__cfReply = function (token, json) {
    var cb = pending[token];
    delete pending[token];
    if (!cb) return;
    var data;
    try { data = JSON.parse(json); } catch (err) { cb('Bad reply from TV'); return; }
    if (data && data.error) cb(data.error); else cb(null, data);
  };
  function call(method, arg, cb, timeout) {
    var token = 'r' + (++seq), timer = setTimeout(function () {
      if (pending[token]) { delete pending[token]; cb('The TV did not respond. Please try again.'); }
    }, timeout || 15000);
    pending[token] = function (err, data) { clearTimeout(timer); cb(err, data); };
    try { bridge()[method](token, arg || ''); }
    catch (err) { delete pending[token]; clearTimeout(timer); cb(String(err && err.message || err)); }
  }

  /* Remote Back arrives from Java as a synthetic Escape key. */
  window.__cfKey = function (code, type) {
    var ev = document.createEvent('Event');
    ev.initEvent(type, true, true);
    try { Object.defineProperty(ev, 'keyCode', { get: function () { return code; } }); } catch (err) { ev.keyCode = code; }
    document.dispatchEvent(ev);
  };

  function launchApp(id, done) {
    if (!bridge()) { unavailable(done); return; }
    var brand = TIZEN[id] || (PACKAGES[id] ? id : BRAND_OF[id]);
    var candidates = brand ? PACKAGES[brand].slice() : [];
    if (!TIZEN[id] && !PACKAGES[id] && candidates.indexOf(id) < 0) candidates.unshift(id);
    var err = '';
    for (var i = 0; i < candidates.length; i++) {
      err = bridge().launch(candidates[i]);
      if (!err) { done(null); return; }
    }
    done({ message: 'This app is not installed on the TV.', detail: err === 'not-installed' ? 'Install it from Google Play, or remove it from Home.' : err });
  }
  function launch(brand, done) { launchApp(brand, done); }
  function art(done) { if (!bridge()) { unavailable(done); return; } result(done, bridge().screensaver()); }
  function home(done) { if (!bridge()) { unavailable(done); return; } result(done, bridge().openHome()); }
  function settings(done) { if (!bridge()) { unavailable(done); return; } result(done, bridge().openSettings()); }

  function apps(done) {
    if (!bridge()) { unavailable(done); return; }
    call('apps', '', function (err, list) {
      if (err) { done({ message: 'Could not read installed apps.', detail: err }); return; }
      var out = [];
      list.forEach(function (a) {
        if (!a.pkg || !a.name || HIDDEN.test(a.pkg)) return;
        var brand = BRAND_OF[a.pkg] || '', primary = ORDER.indexOf(brand) >= 0;
        out.push({ appId: a.pkg, name: a.name, brand: brand, icon: '/cleanframe-icon/' + a.pkg, rank: primary ? ORDER.indexOf(brand) : brand ? 20 : 30 });
      });
      out.sort(function (a, b) { return a.rank - b.rank || a.name.toLowerCase().localeCompare(b.name.toLowerCase()); });
      done(null, out);
    }, 30000);
  }

  var inputs = {}, sourceCancel = null;
  function cancelSource() { if (sourceCancel) sourceCancel(); }
  function sources(done) {
    if (!bridge()) { unavailable(done); return; }
    call('inputs', '', function (err, list) {
      if (err) { done({ message: 'Could not read the TV inputs.', detail: err }); return; }
      inputs = {};
      done(null, list.map(function (input, i) {
        inputs[i + 1] = input.id;
        return { number: i + 1, name: input.name || 'HDMI ' + (i + 1), connected: input.connected !== false, active: false };
      }));
    });
  }
  function setSource(port, done) {
    if (!bridge()) { unavailable(done); return; }
    var id = inputs[port];
    if (!id) { done({ message: 'This HDMI input is no longer available.' }); return; }
    var err = bridge().setInput(id);
    if (err) done({ message: 'The TV could not switch to this input.', detail: err });
    else done(null, { number: port, name: 'HDMI ' + port });
  }

  window.FrameDevice = { launch: launch, launchApp: launchApp, art: art, home: home, settings: settings, apps: apps, sources: sources, setSource: setSource, cancelSource: cancelSource };
}());
