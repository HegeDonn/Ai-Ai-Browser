import Foundation

/// The ONE host normalizer and the ONE same-site predicate for the whole app.
///
/// The sealed-room routing (SiteStores / TabManager / BrowserTab) and the purge
/// logic (RememberedSites.purgeData / purgeForgottenData) MUST share this
/// definition of "same site". If they ever diverge — say routing puts a host in
/// a container that the purge predicate doesn't recognize as the same site —
/// data survives a forget, or a remembered login gets wiped, and the privacy
/// model silently breaks. Any new "is this the same site?" question belongs
/// here, not in a local helper.

/// Canonical form of a host: a leading "www." is stripped, nil becomes "".
/// Case is left untouched (URL(string:).host already lowercases real hosts).
func siteHost(_ host: String?) -> String {
    guard let host else { return "" }
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
}

/// Do two hosts belong to the same site? True when the www-stripped hosts are
/// equal or one is a subdomain of the other — either direction, because WebKit
/// data records use the registrable domain ("yle.fi") while we store full
/// hosts ("areena.yle.fi").
func sameSite(_ a: String?, _ b: String?) -> Bool {
    guard let a, let b else { return a == nil && b == nil }
    let x = siteHost(a), y = siteHost(b)
    return x == y || x.hasSuffix("." + y) || y.hasSuffix("." + x)
}
