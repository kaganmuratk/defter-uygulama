import SwiftUI

// Taşıma ve "nereye kaydedilsin?" (Kağan 2026-12-12): defter/PDF'i bir klasöre, alt klasöre ya da ana sayfaya taşır;
// Paylaş → Mürekkep ile gelen PDF'i kaydetmeden önce ad + yer sorar (Notability'deki gibi).
// Çizimler, yazılar ve PDF dosyası part kimliğine bağlıdır: taşıma yalnız listedeki yeri değiştirir, veri kopyalanmaz.

/// Kaydetme/taşıma hedefi. dersId nil = Defterler (ana sayfa); değilse klasör (bölüm 0) ya da alt klasörü (bölüm no).
struct KendiHedef: Hashable, Identifiable {
    let dersId: String?
    let bolumNo: Int
    let ad: String
    let alt: Bool
    var id: String { (dersId ?? "kok") + "#\(bolumNo)" }
    static let kokId = "kok#0"
}

/// Paylaş/Aktar ile gelen, henüz kaydedilmemiş PDF (geçici kopya)
struct GelenPdf: Identifiable {
    let id = UUID()
    let url: URL
}

/// Taşınacak öğe: hangi kitabın hangi bölümünde
struct TasiIstegi: Identifiable {
    let id = UUID()
    let partId: String
    let dersId: String
    let bolumNo: Int
    let ad: String
}

extension IcerikYonetici {
    /// Ana sayfa, her klasör ve her alt klasör (klasör sırasıyla)
    var kendiHedefler: [KendiHedef] {
        var l = [KendiHedef(dersId: nil, bolumNo: 0, ad: "Defterler", alt: false)]
        for d in kendi where d.klasor == true {
            l.append(KendiHedef(dersId: d.id, bolumNo: 0, ad: d.baslik, alt: false))
            for b in d.bolumler where b.no != 0 { l.append(KendiHedef(dersId: d.id, bolumNo: b.no, ad: b.baslik, alt: true)) }
        }
        return l
    }

    /// Öğenin şu an durduğu yerin hedef kimliği (klasör dışındaki tek öğelik defter = ana sayfa)
    func hedefId(dersId: String, bolumNo: Int) -> String {
        kendi.first { $0.id == dersId }?.klasor == true ? "\(dersId)#\(bolumNo)" : KendiHedef.kokId
    }

    /// Öğeyi başka bir yere taşır. Kaynak, ana sayfadaki tek öğelik defterse o defter kaydı da kalkar.
    func partTasi(_ partId: String, nereden dersId: String, _ bolumNo: Int, nereye h: KendiHedef) {
        guard h.id != hedefId(dersId: dersId, bolumNo: bolumNo),
              let di = kendi.firstIndex(where: { $0.id == dersId }),
              let bi = kendi[di].bolumler.firstIndex(where: { $0.no == bolumNo }),
              let pi = kendi[di].bolumler[bi].partlar.firstIndex(where: { $0.id == partId }) else { return }
        // Hedef var mı: önce doğrula, sonra çıkar (yarım taşıma olmasın)
        if let hd = h.dersId {
            guard let i = kendi.firstIndex(where: { $0.id == hd }), kendi[i].bolumler.contains(where: { $0.no == h.bolumNo }) else { return }
        }
        var p = kendi[di].bolumler[bi].partlar.remove(at: pi)
        if kendi[di].klasor != true && kendi[di].bolumler.allSatisfy({ $0.partlar.isEmpty }) { kendi.remove(at: di) }
        if let hd = h.dersId, let i = kendi.firstIndex(where: { $0.id == hd }), let j = kendi[i].bolumler.firstIndex(where: { $0.no == h.bolumNo }) {
            p.no = (kendi[i].bolumler[j].partlar.map { $0.no }.max() ?? 0) + 1
            kendi[i].bolumler[j].partlar.append(p)
        } else {
            p.no = 1
            kendi.append(Ders(id: KendiDepo.yeniId(), baslik: p.baslik, kaynak: nil, bolumler: [Bolum(no: 1, baslik: p.baslik, partlar: [p])]))
        }
        kendiKaydet()
    }

    /// Gelen PDF'i seçilen yere kaydeder; kaydedilen öğeyi döndürür
    func pdfKaydet(_ url: URL, ad: String, nereye h: KendiHedef) -> PartOzet? {
        if let hd = h.dersId {
            return partEkle(hd, h.bolumNo, ad: ad, pdf: url)
        }
        return kendiKitapOlustur(ad, pdf: url)
    }
}

/// Hedef satırı: ana sayfa evi, klasör, alt klasör içeride
private struct HedefSatiri: View {
    let h: KendiHedef
    let secili: Bool
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: h.dersId == nil ? "house" : (h.alt ? "folder" : "folder.fill"))
                .font(.system(size: 15)).foregroundStyle(Tema.soluk).frame(width: 22)
            Text(h.ad).font(.system(size: 16)).foregroundStyle(Tema.murekkep).lineLimit(1)
            Spacer()
            if secili { Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Tema.vurgu) }
        }
        .padding(.leading, h.alt ? 30 : 0)
        .contentShape(Rectangle())
    }
}

/// Paylaş → Mürekkep: "Nereye kaydedilsin?" (ad, yer, yeni klasör; Kaydet / Kaydet ve aç)
struct IceAktarSayfasi: View {
    @EnvironmentObject var icerik: IcerikYonetici
    let gelen: GelenPdf
    let bitti: (PartOzet?, Bool) -> Void      // (kaydedilen, hemen açılsın mı); vazgeçince (nil, false)
    @State private var ad: String
    @State private var secili = KendiHedef.kokId
    @State private var adIstegi: AdIstegi?

    init(gelen: GelenPdf, bitti: @escaping (PartOzet?, Bool) -> Void) {
        self.gelen = gelen; self.bitti = bitti
        _ad = State(initialValue: gelen.url.deletingPathExtension().lastPathComponent)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Ad") {
                    TextField("Ad", text: $ad).accessibilityIdentifier("iceAktarAd")
                }
                Section("Nereye kaydedilsin?") {
                    ForEach(icerik.kendiHedefler) { h in
                        Button { secili = h.id } label: { HedefSatiri(h: h, secili: secili == h.id) }
                            .buttonStyle(.plain).accessibilityIdentifier("hedef-" + h.id)
                    }
                    Button {
                        adIstegi = AdIstegi(baslik: "Yeni klasör", ilk: "") { secili = icerik.klasorOlustur($0) + "#0" }
                    } label: { Label("Yeni klasör", systemImage: "folder.badge.plus") }
                    .accessibilityIdentifier("hedefYeniKlasor")
                }
                Section {
                    Button { kaydet(ac: true) } label: {
                        Text("Kaydet ve aç").font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity)
                    }
                    .disabled(bosAd).accessibilityIdentifier("kaydetVeAc")
                }
            }
            .navigationTitle("PDF'i kaydet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { bitti(nil, false) }.accessibilityIdentifier("iceAktarVazgec") }
                ToolbarItem(placement: .confirmationAction) { Button("Kaydet") { kaydet(ac: false) }.disabled(bosAd).accessibilityIdentifier("iceAktarKaydet") }
            }
        }
        .adSorusu($adIstegi)
        .interactiveDismissDisabled()
    }

    private var bosAd: Bool { ad.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func kaydet(ac: Bool) {
        let h = icerik.kendiHedefler.first { $0.id == secili } ?? icerik.kendiHedefler[0]
        let p = icerik.pdfKaydet(gelen.url, ad: ad.trimmingCharacters(in: .whitespacesAndNewlines), nereye: h)
        bitti(p, ac)
    }
}

/// "Taşı…": hedef listesi, şu anki yer hariç; yeni klasör açıp içine taşıma da olur
struct TasiSayfasi: View {
    @EnvironmentObject var icerik: IcerikYonetici
    let istek: TasiIstegi
    let kapat: () -> Void
    @State private var adIstegi: AdIstegi?

    var body: some View {
        let simdiki = icerik.hedefId(dersId: istek.dersId, bolumNo: istek.bolumNo)
        NavigationStack {
            Form {
                Section("“\(istek.ad)” nereye taşınsın?") {
                    ForEach(icerik.kendiHedefler.filter { $0.id != simdiki }) { h in
                        Button { tasi(h) } label: { HedefSatiri(h: h, secili: false) }
                            .buttonStyle(.plain).accessibilityIdentifier("tasi-" + h.id)
                    }
                    Button {
                        adIstegi = AdIstegi(baslik: "Yeni klasör", ilk: "") { ad in
                            let id = icerik.klasorOlustur(ad)
                            if let h = icerik.kendiHedefler.first(where: { $0.id == id + "#0" }) { tasi(h) }
                        }
                    } label: { Label("Yeni klasör", systemImage: "folder.badge.plus") }
                    .accessibilityIdentifier("tasiYeniKlasor")
                }
            }
            .navigationTitle("Taşı")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { kapat() } } }
        }
        .adSorusu($adIstegi)
    }

    private func tasi(_ h: KendiHedef) {
        icerik.partTasi(istek.partId, nereden: istek.dersId, istek.bolumNo, nereye: h)
        kapat()
    }
}

extension View {
    func tasiSayfasi(_ istek: Binding<TasiIstegi?>) -> some View {
        sheet(item: istek) { i in TasiSayfasi(istek: i) { istek.wrappedValue = nil } }   // ortam nesneleri sayfaya kendiliğinden geçer (AyarEkrani gibi)
    }
}

/// Bağlam menüsündeki "Taşı…" düğmesi
struct TasiDugmesi: View {
    let eylem: () -> Void
    var body: some View {
        Button(action: eylem) { Label("Taşı…", systemImage: "folder") }
    }
}
