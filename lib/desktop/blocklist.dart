// Bundled shield blocklist subset for Linux (well-known ad/tracker
// domains). This is intentionally a subset, not a full EasyList: the UI
// labels the Linux shield as a domain blocklist + cosmetic hiding, with
// no Firefox extensions. Matching is exact-host or subdomain.
const List<String> kBlockDomains = [
  // Google ads / analytics
  'doubleclick.net', 'googlesyndication.com', 'googleadservices.com',
  'google-analytics.com', 'googletagmanager.com', 'googletagservices.com',
  'adservice.google.com', 'pagead2.googlesyndication.com',
  'tpc.googlesyndication.com', 'partner.googleadservices.com',
  'www.googleadservices.com', 'www.googletagmanager.com',
  // Meta / social trackers
  'connect.facebook.net', 'pixel.facebook.com', 'analytics.twitter.com',
  'ads-twitter.com', 'static.ads-twitter.com', 'snap.licdn.com',
  'px.ads.linkedin.com', 'analytics.tiktok.com', 'business-api.tiktok.com',
  // Amazon / Microsoft ads
  'amazon-adsystem.com', 'aax.amazon-adsystem.com', 'adsystem.amazon.com',
  'bat.bing.com', 'c.bing.com', 'clarity.ms',
  // Ad networks / exchanges
  'adnxs.com', 'adsrvr.org', 'adform.net', 'adroll.com', 'criteo.com',
  'criteo.net', 'taboola.com', 'outbrain.com', 'mgid.com', 'revcontent.com',
  'propellerads.com', 'popads.net', 'popcash.net', 'adcash.com',
  'exoclick.com', 'juicyads.com', 'trafficjunky.net', 'ero-advertising.com',
  'doubleverify.com', 'adsafeprotected.com', 'moatads.com', 'scorecardresearch.com',
  'quantserve.com', 'quantcount.com', 'chartbeat.com', 'parsely.com',
  'hotjar.com', 'fullstory.com', 'mouseflow.com', 'crazyegg.com',
  'mixpanel.com', 'segment.io', 'segment.com', 'amplitude.com',
  'heap.io', 'heapanalytics.com', 'kissmetrics.com', 'optimizely.com',
  'vwo.com', 'abtasty.com', 'smartlook.com', 'logrocket.com',
  // Fingerprinting / identity
  'fingerprintjs.com', 'fpjs.io', 'iovation.com', 'threatmetrix.com',
  'perimeterx.net', 'px-cloud.net', 'kasada.io', 'arkoselabs.com',
  'funcaptcha.com', 'hcaptcha.com', 'recaptcha.net',
  // Misc trackers / popups
  'onesignal.com', 'pushwoosh.com', 'addthis.com', 'sharethis.com',
  'disqus.com', 'disquscdn.com', 'zqtk.net', 'everesttech.net',
  'demdex.net', 'omtrdc.net', '2o7.net', 'adobedtm.com', 'evergage.com',
  'bluekai.com', 'krxd.net', 'agkn.com', 'rlcdn.com', 'casalemedia.com',
  'contextweb.com', 'pubmatic.com', 'rubiconproject.com', 'openx.net',
  'appnexus.com', 'indexww.com', 'smartadserver.com', 'teads.tv',
  'spotxchange.com', 'springserve.com', 'stickyadstv.com', 'improvedigital.com',
  'yieldmo.com', 'sharethrough.com', 'triplelift.com', 'gumgum.com',
  'media.net', 'infolinks.com', 'kontera.com', 'vibrantmedia.com',
  'skimresources.com', 'viglink.com', 'sovrn.com', 'lijit.com',
  'bidswitch.net', 'districtm.io', 'emxdgt.com', 'richaudience.com',
  'adition.com', 'yieldlab.net', 'stroeerdigitalmedia.de', 'plista.com',
  'ligatus.com', 'kargo.com', 'nativo.com', 'polar.me', 'zergnet.com',
  // Crypto miners / malvertising staples
  'coinhive.com', 'coinimp.com', 'minero.cc', 'cryptoloot.pro',
  'ad-maven.com', 'clickadu.com', 'hilltopads.net', 'richads.com',
  'pushground.com', 'evadav.com', 'rollerads.com', 'galaksion.com',
];

/// True when [host] equals or is a subdomain of a blocklisted domain.
bool isHostBlocked(String host, [List<String> domains = kBlockDomains]) {
  final h = host.toLowerCase();
  if (h.isEmpty) return false;
  for (final d in domains) {
    if (h == d || h.endsWith('.$d')) return true;
  }
  return false;
}
