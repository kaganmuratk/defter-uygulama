import Foundation
import CoreGraphics

// Part başına kullanıcının konumu: en son çıkılan sayfa ve "Burada kaldım" ile işaretlenen sayfa (sayfa anahtarı).
// Yalnız cihazda durur (Application Support/Defter/konum.json); sunucudaki ilerleme biçimine dokunmaz. Yedeğe dahildir.
enum Konum {
    struct Kayit: Codable, Equatable {
        var son: String?       // part'tan en son çıkılan/bakılan sayfa
        var kaldim: String?    // "Burada kaldım" sayfası
        var nokta: [Double]?   // 2026-11-27: `son` sayfası içindeki kaydırma noktası (PDF sayfa koordinatı x, y); eski kayıtlarda yok
        var acilis: Double?    // 2026-11-27: part'ın en son açıldığı an (ms); sade ana sayfa "kaldığın yer" ve sıralama için
    }

    static var url: URL { Depo.kok.appendingPathComponent("konum.json") }
    private static var onbellek: [String: Kayit]?

    static var tum: [String: Kayit] {
        if let o = onbellek { return o }
        let v = Depo.oku([String: Kayit].self, url) ?? [:]
        onbellek = v
        return v
    }

    static func son(_ partId: String) -> String? { tum[partId]?.son }
    /// `son` sayfasındaki kaydırma noktası (yalnız o sayfaya aitse anlamlı)
    static func nokta(_ partId: String) -> CGPoint? {
        guard let n = tum[partId]?.nokta, n.count == 2 else { return nil }
        return CGPoint(x: n[0], y: n[1])
    }
    /// Çıkarken/arka plana geçerken: sayfa + sayfa içi nokta birlikte yazılır
    static func noktaYaz(_ partId: String, _ anahtar: String, _ p: CGPoint) {
        var t = tum
        var k = t[partId] ?? Kayit()
        let n = [Double(p.x).rounded(), Double(p.y).rounded()]
        if k.son == anahtar && k.nokta == n { return }
        k.son = anahtar; k.nokta = n
        t[partId] = k
        kaydet(t)
    }
    static func kaldim(_ partId: String) -> String? { tum[partId]?.kaldim }
    static func acilis(_ partId: String) -> Double? { tum[partId]?.acilis }
    /// Part açılınca (ve kapanınca) çağrılır: "en son açılan" bilgisi
    static func acildi(_ partId: String) {
        var t = tum
        var k = t[partId] ?? Kayit()
        k.acilis = Zaman.simdi
        t[partId] = k
        kaydet(t)
    }

    static func sonYaz(_ partId: String, _ anahtar: String) {
        var t = tum
        var k = t[partId] ?? Kayit()
        if k.son == anahtar { return }
        k.son = anahtar
        k.nokta = nil          // sayfa değişti: eski sayfanın noktası geçersiz
        t[partId] = k
        kaydet(t)
    }
    static func kaldimYaz(_ partId: String, _ anahtar: String?) {
        var t = tum
        var k = t[partId] ?? Kayit()
        if k.kaldim == anahtar { return }
        k.kaldim = anahtar
        t[partId] = k
        kaydet(t)
    }
    /// Silinen part'ın konumunu temizler
    static func temizle(_ partId: String) {
        var t = tum
        if t.removeValue(forKey: partId) != nil { kaydet(t) }
    }
    /// Yedekten geri yükleme sonrası diskten yeniden okunsun
    static func yenile() { onbellek = nil }

    private static func kaydet(_ t: [String: Kayit]) {
        onbellek = t
        if !Ayar.ornek { Depo.yaz(t, url) }
    }
}
