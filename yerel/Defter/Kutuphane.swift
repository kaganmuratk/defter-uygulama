import SwiftUI
import UniformTypeIdentifiers

// Kitaplık: ana ekran (bölüm paneli + kitaplar) → kitap (bölümler) → bölüm (part'lar) → okuyucu (tam ekran).
// Yatayda iki sütun, dikeyde tek sütun. Cam kartlar genel atmosfer görselinin üstünde durur.

struct BolumSecimi: Hashable { let ders: Ders; let bolum: Bolum }

// "Kalınan yer": yalnız okuyucuda "Burada kaldım" ile elle işaretlenen part. İşaret yoksa kalınan yer gösterilmez;
// panel, bitmemiş ilk bölümü açar.
struct DevamYeri {
    let part: PartOzet?
    let ders: Ders
    let bolum: Bolum
    let yarim: Bool

    @MainActor static func bul(_ icerik: IcerikYonetici) -> DevamYeri? {
        guard let plan = icerik.plan else { return nil }
        var tum: [DevamYeri] = []
        for d in plan.dersler { for b in d.bolumler { for p in b.partlar where p.hazir { tum.append(DevamYeri(part: p, ders: d, bolum: b, yarim: false)) } } }
        let yarimlar = tum.filter { icerik.ilerleme[$0.part?.id ?? ""]?.durum == "yarim" }
        if let y = yarimlar.max(by: { (icerik.ilerleme[$0.part?.id ?? ""]?.guncelleme ?? 0) < (icerik.ilerleme[$1.part?.id ?? ""]?.guncelleme ?? 0) }) {
            return DevamYeri(part: y.part, ders: y.ders, bolum: y.bolum, yarim: true)
        }
        guard let ilk = tum.first(where: { icerik.ilerleme[$0.part?.id ?? ""]?.durum != "bitti" }) ?? tum.first else { return nil }
        return DevamYeri(part: nil, ders: ilk.ders, bolum: ilk.bolum, yarim: false)
    }
}

// Part içindeki bölüm başlığı sayısı (önbellekli)
@MainActor enum PartBilgisi {
    private static var sayilar: [String: Int] = [:]
    static func bolumSayisi(_ id: String) -> Int? {
        if let n = sayilar[id] { return n }
        guard let n = IcerikYonetici.ortak.part(id)?.bolumler.count else { return nil }
        sayilar[id] = n
        return n
    }
}

struct DurumDairesi: View {
    let durum: String?
    let no: Int
    var boy: CGFloat = 32
    var vurgulu = false
    var body: some View {
        ZStack {
            if durum == "bitti" {
                Circle().fill(Tema.dolgu)
                Image(systemName: "checkmark").font(.system(size: boy * 0.4, weight: .heavy)).foregroundStyle(Tema.dolguUstu)
            } else if durum == "yarim" {
                Circle().strokeBorder(Tema.vurgu, lineWidth: 1.6)
                Circle().trim(from: 0, to: 0.5).fill(Tema.vurgu).rotationEffect(.degrees(90)).padding(boy * 0.14)
            } else {
                Circle().strokeBorder(vurgulu ? Tema.kartYazi.opacity(0.55) : Tema.soluk, lineWidth: 1.5)
                Text("\(no)").font(Tema.yazi(boy * 0.4, .semibold)).foregroundStyle(vurgulu ? Tema.kartYazi.opacity(0.6) : Tema.soluk)
            }
        }
        .frame(width: boy, height: boy)
    }
}

struct IlerlemeHalkasi: View {
    let biten: Int; let toplam: Int
    var body: some View {
        let oran: CGFloat = toplam > 0 ? CGFloat(biten) / CGFloat(toplam) : 0
        ZStack {
            Circle().stroke(Tema.soluk.opacity(0.28), lineWidth: 6)
            Circle().trim(from: 0, to: max(oran, biten > 0 ? 0.04 : 0)).stroke(Tema.dolgu, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
            Text("\(biten)/\(toplam)").font(Tema.yazi(14, .semibold)).foregroundStyle(Tema.murekkep).monospacedDigit()
        }
        .frame(width: 66, height: 66)
    }
}

struct GeriDugmesi: View {
    let ad: String
    @Environment(\.dismiss) private var kapat
    var body: some View {
        Button { kapat() } label: {
            if Duzen.sade {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                    Text(ad).font(.system(size: 15, weight: .medium)).tracking(-0.15).lineLimit(1)
                }
                .foregroundStyle(Tema.soluk).padding(.vertical, 10).padding(.trailing, 12).contentShape(Rectangle())
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 14, weight: .bold))
                    Text(ad).font(Tema.yazi(14, .semibold))
                }
                .foregroundStyle(Tema.murekkep).padding(.leading, 12).padding(.trailing, 18).padding(.vertical, 10).camYuzey(24)
            }
        }
        .buttonStyle(.plain).accessibilityIdentifier("geri-liste")
    }
}

struct KutuphaneEkrani: View {
    @EnvironmentObject var icerik: IcerikYonetici
    @State private var acikPart: (PartOzet, Part)?
    @State private var ikinciPart: (PartOzet, Part)?     // yan yana görünümün ikinci bölmesi
    @State private var seciciAcik = false
    @State private var acikHedef: String?
    @State private var ayarAcik = false
    @State private var adIstegi: AdIstegi?
    @State private var silIstegi: SilIstegi?
    @State private var tasiIstegi: TasiIstegi?
    @State private var gelen: GelenPdf?          // Paylaş → Mürekkep ile gelen PDF (icerik.gelenPdf'in ekrandaki kopyası)
    @State private var pdfSec = false
    @State private var aramaAcik = false
    @State private var arama = ""
    @FocusState private var aramaOdak: Bool
    @ObservedObject private var yedek = Yedek.ortak

    var body: some View {
        NavigationStack {
            GeometryReader { g in
                let genis = g.size.width > 900 && g.size.width > g.size.height   // yatayda iki sütun, dikeyde tek sütun
                ScrollView {
                    if Duzen.sade { sadeAna(g) } else {
                    VStack(alignment: .leading, spacing: 26) {
                        ust
                        if !yedek.klasorVar && !icerik.kendi.isEmpty && !Ayar.ornek { yedekUyarisi }
                        if genis {
                            HStack(alignment: .top, spacing: 38) {
                                bolumPaneli.frame(width: min(640, g.size.width * 0.52))
                                kitaplar
                            }
                        } else {
                            bolumPaneli
                            kitaplar
                        }
                    }
                    .padding(.horizontal, genis ? 52 : 26).padding(.vertical, 30)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await icerik.indir(); await Senkron.ortak.hepsi() }
            }
            .background(Atmosfer())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Ders.self) { d in KitapEkrani(ders: d, ac: ac) }
            .navigationDestination(for: BolumSecimi.self) { s in BolumEkrani(ders: s.ders, bolum: s.bolum, ac: ac) }
        }
        .sheet(isPresented: $ayarAcik) { AyarEkrani() }
        .adSorusu($adIstegi).silOnayi($silIstegi).tasiSayfasi($tasiIstegi)
        .fileImporter(isPresented: $pdfSec, allowedContentTypes: [.pdf], onCompletion: pdfAl)
        // Paylaş → Mürekkep: okuyucu kapalıyken ana ekranda, açıkken okuyucunun üstünde sorar
        .sheet(item: Binding(get: { acikPart == nil ? gelen : nil }, set: { if $0 == nil { gelen = nil } })) { g in iceAktar(g) }
        .onAppear { gelen = icerik.gelenPdf }
        .onChange(of: icerik.gelenPdf?.id) { _, _ in gelen = icerik.gelenPdf }
        .fullScreenCover(isPresented: Binding(get: { acikPart != nil }, set: { if !$0 { acikPart = nil } })) {
            if let acik = acikPart {
                BolunmusEkran(
                    ana: AnyView(OkuyucuEkrani(partOzet: acik.0, part: acik.1, kapat: { if let a = acikPart { Konum.acildi(a.1.id) }; acikPart = nil; acikHedef = nil; ikinciPart = nil },
                                               atla: { id, hedef in
                                                   guard let o = partOzet(id), let p = icerik.part(id) else { return }
                                                   Konum.acildi(id); acikHedef = hedef; acikPart = (o, p)
                                               }, hedef: acikHedef, yanYana: { seciciAcik = true })
                        .id(acik.1.id)),
                    ikinci: ikinciPart.map { i in
                        AnyView(OkuyucuEkrani(partOzet: i.0, part: i.1, kapat: { ikinciPart = nil }, ikinciBolme: true).id("2-" + i.1.id))
                    })
                .ignoresSafeArea(.container, edges: .bottom)
                .sheet(item: Binding(get: { acikPart != nil ? gelen : nil }, set: { if $0 == nil { gelen = nil } })) { g in iceAktar(g) }
                .sheet(isPresented: $seciciAcik) {
                    YanYanaSecici(icerik: icerik, haric: [acik.1.id] + (ikinciPart.map { [$0.1.id] } ?? [])) { o in
                        if let p = icerik.part(o.id) { ikinciPart = (o, p) }
                        seciciAcik = false
                    }
                }
            }
        }
    }

    private func iceAktar(_ g: GelenPdf) -> some View {
        IceAktarSayfasi(gelen: g) { p, acilsin in
            gelenPdfBitti(); gelen = nil
            if acilsin, let p { DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { ac(p) } }
        }
        .environmentObject(icerik)
    }

    private var ust: some View {
        HStack {
            Text("Defter").font(Tema.baslik(40, .semibold)).foregroundStyle(Tema.murekkep)
            Spacer()
            Button { ayarAcik = true } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 19, weight: .medium)).foregroundStyle(Tema.murekkep)
                    .frame(width: 48, height: 48).camYuzey(24)
            }
            .buttonStyle(.plain).accessibilityIdentifier("ayarlar")
        }
    }

    // Yedek seçilmemişken kendi kitap/not varsa küçük hatırlatma
    private var yedekUyarisi: some View {
        Button { ayarAcik = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "icloud.slash").font(.system(size: 17, weight: .medium))
                Text("Yedek kapalı: kendi kitapların ve notların yalnız bu iPad'de. Ayarlar → Yedek'ten bir klasör seç.")
                    .font(Tema.yazi(14, .medium)).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(Tema.murekkep).padding(.horizontal, 18).padding(.vertical, 14).camYuzey(20)
        }
        .buttonStyle(.plain).accessibilityIdentifier("yedekUyari")
    }

    // Sol panel: kalınan yerin bölümü ve part listesi
    @ViewBuilder private var bolumPaneli: some View {
        if let d = DevamYeri.bul(icerik) {
            BolumPaneli(devam: d, ac: ac)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ProgressView()
                Text(icerik.hata ?? "İçerik indiriliyor…").font(Tema.yazi(15)).foregroundStyle(Tema.soluk)
            }
            .padding(28).frame(maxWidth: .infinity, alignment: .leading).camYuzey(30)
        }
    }

    private var kitaplar: some View {
        let dersler: [Ders] = icerik.dersler
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Etiket(yazi: "Kitaplar")
                Spacer()
                // Kendi kitabın: bölüm/part yok; boş defter (sayfa deseni seç) ya da PDF. Sayfalar alt alta, yukarı-aşağı kayar.
                Menu {
                    Button { adIstegi = AdIstegi(baslik: "Yeni klasör", ilk: "") { icerik.klasorOlustur($0) } } label: { Label("Klasör", systemImage: "folder.badge.plus") }
                    Divider()
                    Button { yeniDefter("cizgili") } label: { Label("Çizgili defter", systemImage: "line.3.horizontal") }
                    Button { yeniDefter("kareli") } label: { Label("Kareli defter", systemImage: "squareshape.split.3x3") }
                    Button { yeniDefter("noktali") } label: { Label("Noktalı defter", systemImage: "circle.grid.3x3") }
                    Button { yeniDefter("duz") } label: { Label("Düz defter", systemImage: "doc") }
                    Divider()
                    Button { pdfSec = true } label: { Label("PDF kitap ekle", systemImage: "square.and.arrow.down") }
                } label: { EkleDugmesi(ad: "Yeni kitap") }
                    .accessibilityIdentifier("yeniKitap")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 250), spacing: 24, alignment: .top)], alignment: .leading, spacing: 28) {
                ForEach(Array(dersler.enumerated()), id: \.element.id) { i, d in
                    kitapOgesi(d, i)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Kendi kitap tek part'lıysa doğrudan okuyucuda açılır; hazır kitaplar (ve eski çok partlı kendi kitaplar) bölüm ekranına gider
    @ViewBuilder private func kitapOgesi(_ d: Ders, _ i: Int) -> some View {
        if let p = icerik.tekPart(d) {
            Button { ac(p) } label: { KitapKarti(ders: d, sira: i) }
                .buttonStyle(.plain).accessibilityIdentifier("kitap-" + d.id)
                .contextMenu { kitapMenusu(d) }
        } else {
            NavigationLink(value: d) { KitapKarti(ders: d, sira: i) }
                .buttonStyle(.plain).accessibilityIdentifier("kitap-" + d.id)
                .contextMenu { kitapMenusu(d) }
        }
    }
    @ViewBuilder private func kitapMenusu(_ d: Ders) -> some View {
        if d.id.hasPrefix("k-") {
            Button { adIstegi = AdIstegi(baslik: d.klasor == true ? "Klasörün adı" : "Kitabın adı", ilk: d.baslik) { icerik.kitapAdi(d.id, $0) } } label: { Label("Adı değiştir", systemImage: "pencil") }
            if let p = icerik.tekPart(d) {
                TasiDugmesi { tasiIstegi = TasiIstegi(partId: p.id, dersId: d.id, bolumNo: d.bolumler[0].no, ad: d.baslik) }
                Button { icerik.klasoreCevir(d.id) } label: { Label("Klasöre çevir", systemImage: "folder.badge.plus") }
            }
            Button(role: .destructive) { silIstegi = SilIstegi(ad: d.baslik) { icerik.kitapSil(d.id) } } label: { Label("Sil", systemImage: "trash") }
        }
    }
    private func yeniDefter(_ desen: String) {
        adIstegi = AdIstegi(baslik: "Yeni defter", ilk: "") { icerik.kendiKitapOlustur($0, desen: desen) }
    }
    private func pdfAl(_ sonuc: Result<URL, Error>) {
        guard case .success(let u) = sonuc else { return }
        let eris = u.startAccessingSecurityScopedResource()
        defer { if eris { u.stopAccessingSecurityScopedResource() } }
        icerik.kendiKitapOlustur(u.deletingPathExtension().lastPathComponent, pdf: u)
    }

    private func ac(_ o: PartOzet) {
        guard o.hazir, let p = icerik.part(o.id) else { return }
        Konum.acildi(o.id)
        acikPart = (o, p)
    }

    // MARK: Sade ana sayfa (R11, Kağan 2026-11-27)
    // Ortada kaldığın yer ("Dalgalar, sayfa 12."; dokununca oradan açılır), Yeni not + Ara, altında tek camsı kutuda
    // tüm defterler (Fizyoloji dahil) en son açılana göre satır satır. Üst şerit yok; Ayarlar kutu başlığında dişli.
    private struct SonAcilan { let ders: Ders; let part: PartOzet; let zaman: Double }

    private func sonAcilis(_ d: Ders) -> Double? {
        let partlar = d.bolumler.flatMap { $0.partlar }
        let a = partlar.compactMap { Konum.acilis($0.id) }.max()
        if a != nil || d.id.hasPrefix("k-") { return a }
        return partlar.compactMap { icerik.ilerleme[$0.id]?.guncelleme }.max()   // hazır kitapta eski ilerleme kaydı
    }
    private var sonAcilan: SonAcilan? {
        var en: SonAcilan?
        // 2026-11-27 Kağan: "devam etme olayı sadece fizyoloji kitabında kalsın" → kendi defterler (k-) sayılmaz
        for d in icerik.dersler where !d.id.hasPrefix("k-") {
            for p in d.bolumler.flatMap({ $0.partlar }) where p.hazir {
                if let z = Konum.acilis(p.id), z > (en?.zaman ?? 0) { en = SonAcilan(ders: d, part: p, zaman: z) }
            }
        }
        return en
    }
    private var siraliDersler: [Ders] {
        let z = Dictionary(uniqueKeysWithValues: icerik.dersler.map { ($0.id, sonAcilis($0) ?? 0) })
        let liste = icerik.dersler.enumerated().sorted { a, b in
            let za = z[a.element.id] ?? 0, zb = z[b.element.id] ?? 0
            return za != zb ? za > zb : a.offset < b.offset
        }.map { $0.element }
        let q = arama.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return liste }
        return liste.filter { d in
            d.baslik.localizedStandardContains(q) || d.bolumler.contains { b in b.baslik.localizedStandardContains(q) || b.partlar.contains { $0.baslik.localizedStandardContains(q) } }
        }
    }
    /// "sayfa 12." (kendi defter: son bakılan sayfa), "part 3." (hazır kitap)
    private func konumYazisi(_ p: PartOzet) -> String {
        guard p.id.hasPrefix("k-") else { return "part \(p.no)." }
        guard let a = Konum.son(p.id) else { return "sayfa 1." }
        let k = p.id + "|" + a
        if let y = Self.konumOnbellek[k] { return y }
        // Kayıt dosyası çizimleri de taşır (büyük olabilir): her çizimde okunmasın diye sayfa+part başına bir kez
        let y: String
        if let sira = Depo.partKaydi(p.id).sira, let i = sira.firstIndex(of: a) { y = "sayfa \(i + 1)." }
        else if a.hasPrefix("b"), let i = Int(a.dropFirst()) { y = "sayfa \(i + 1)." }
        else { y = "devam et." }
        Self.konumOnbellek[k] = y
        return y
    }
    @MainActor private static var konumOnbellek: [String: String] = [:]
    private func baslikAdi(_ s: SonAcilan) -> String {
        // Klasördeki öğe: öğenin adı; tek part'lı defter: defterin adı
        if s.ders.klasor == true { return s.part.baslik }
        return s.ders.baslik
    }

    private func sadeAna(_ g: GeometryProxy) -> some View {
        let dar = g.size.width < 720
        return VStack(spacing: 0) {
            sadeGiris(dar: dar)
                .padding(.top, dar ? 64 : max(72, g.size.height * 0.12)).padding(.bottom, dar ? 44 : 60)
            if !yedek.klasorVar && !icerik.kendi.isEmpty && !Ayar.ornek { yedekUyarisi.padding(.bottom, 14) }
            sadeListe
        }
        .frame(maxWidth: 880).frame(maxWidth: .infinity)
        .padding(.horizontal, dar ? 16 : 32).padding(.bottom, 64)
    }

    private func sadeGiris(dar: Bool) -> some View {
        let boy: CGFloat = dar ? 40 : 58
        let son = sonAcilan
        return VStack(spacing: 0) {
            Button { if let s = son { acDers(s.ders, s.part) } } label: {
                VStack(spacing: 0) {
                    Text((son.map(baslikAdi) ?? "Mürekkep") + ",")
                        .font(.system(size: boy, weight: .semibold)).tracking(-boy * 0.045)
                        .foregroundStyle(Tema.murekkep)
                    Text(son.map { konumYazisi($0.part) } ?? "yeni bir sayfa.")
                        .font(Tema.italik(boy * 1.06)).tracking(-boy * 0.01)
                        .foregroundStyle(LinearGradient(colors: [Color(UIColor(onaltilik: "9fdcbf")), Color(UIColor(onaltilik: "4fe3a8"))], startPoint: .leading, endPoint: .trailing))
                }
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("devam")   // disabled yok: soluk görünmesin; boşken eylem zaten yok
            if let s = son {
                Text("Kaldığın yer · " + GecenZaman.yazi(s.zaman, once: true))
                    .font(.system(size: 16)).tracking(-0.16).foregroundStyle(Tema.soluk).padding(.top, 16)
            }
            HStack(spacing: 8) {
                yeniMenusu { SadeHap(simge: "plus", ad: "Yeni not", birincil: true) }
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { aramaAcik.toggle() }
                    if aramaAcik { aramaOdak = true } else { arama = ""; aramaOdak = false }
                } label: { SadeHap(simge: aramaAcik ? "xmark" : "magnifyingglass", ad: aramaAcik ? "Kapat" : "Ara", birincil: false) }
                .buttonStyle(.plain).accessibilityIdentifier("ara")
            }
            .padding(.top, 28)
        }
        .frame(maxWidth: .infinity)
    }

    private func yeniMenusu<L: View>(@ViewBuilder _ etiket: () -> L) -> some View {
        Menu {
            Button { adIstegi = AdIstegi(baslik: "Yeni klasör", ilk: "") { icerik.klasorOlustur($0) } } label: { Label("Klasör", systemImage: "folder.badge.plus") }
            Divider()
            Button { yeniDefter("cizgili") } label: { Label("Çizgili defter", systemImage: "line.3.horizontal") }
            Button { yeniDefter("kareli") } label: { Label("Kareli defter", systemImage: "squareshape.split.3x3") }
            Button { yeniDefter("noktali") } label: { Label("Noktalı defter", systemImage: "circle.grid.3x3") }
            Button { yeniDefter("duz") } label: { Label("Düz defter", systemImage: "doc") }
            Divider()
            Button { pdfSec = true } label: { Label("PDF kitap ekle", systemImage: "square.and.arrow.down") }
        } label: { etiket() }
        .accessibilityIdentifier("yeniKitap")
    }

    private var sadeListe: some View {
        let liste = siraliDersler
        let enYeni = sonAcilan?.ders.id
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                if aramaAcik {
                    Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(Tema.soluk)
                    TextField("Defter ya da not ara", text: $arama)
                        .font(.system(size: 15)).foregroundStyle(Tema.murekkep)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().focused($aramaOdak)
                        .submitLabel(.search).accessibilityIdentifier("aramaAlani")
                } else {
                    Text("Defterler · \(icerik.dersler.count)").font(.system(size: 12, weight: .medium)).foregroundStyle(Tema.soluk)
                    Spacer()
                }
                Button { ayarAcik = true } label: {
                    Image(systemName: "gearshape").font(.system(size: 15, weight: .regular)).foregroundStyle(Tema.soluk)
                        .frame(width: 34, height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier("ayarlar")
            }
            .padding(.leading, 22).padding(.trailing, 12).frame(height: 50)
            Rectangle().fill(Tema.camKenar).frame(height: 1)
            if icerik.dersler.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(icerik.hata ?? "İçerik indiriliyor…").font(.system(size: 14)).foregroundStyle(Tema.soluk)
                    Spacer()
                }
                .padding(.horizontal, 22).frame(height: 60)
            } else if liste.isEmpty {
                Text("“\(arama)” bulunamadı").font(.system(size: 14)).foregroundStyle(Tema.soluk)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).frame(height: 60)
            }
            ForEach(Array(liste.enumerated()), id: \.element.id) { i, d in
                if i > 0 { Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1) }
                sadeOge(d, enYeni: d.id == enYeni)
            }
        }
        .camYuzey(20)
    }

    @ViewBuilder private func sadeOge(_ d: Ders, enYeni: Bool) -> some View {
        let satir = SadeDefterSatiri(ders: d, zaman: sonAcilis(d), enYeni: enYeni)
        if let p = icerik.tekPart(d) {
            Button { ac(p) } label: { satir }
                .buttonStyle(.plain).accessibilityIdentifier("kitap-" + d.id)
                .contextMenu { kitapMenusu(d) }
        } else {
            NavigationLink(value: d) { satir }
                .buttonStyle(.plain).accessibilityIdentifier("kitap-" + d.id)
                .contextMenu { kitapMenusu(d) }
        }
    }

    /// Kaldığın yere dokununca: o part doğrudan açılır (okuyucu son sayfa + kaydırma noktasına gider)
    private func acDers(_ d: Ders, _ p: PartOzet) { ac(p) }
    private func partOzet(_ id: String) -> PartOzet? { icerik.ozetBul(id) }
}

// Sade düzen: ince çerçeveli koyu hap düğme (birincil olan hafif yeşil ışıklı)
struct SadeHap: View {
    let simge: String
    let ad: String
    let birincil: Bool
    var body: some View {
        let sekil = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(spacing: 8) {
            Image(systemName: simge).font(.system(size: 13, weight: .semibold))
            Text(ad).font(.system(size: 14, weight: .medium))
        }
        .foregroundStyle(birincil ? Tema.murekkep : Tema.soluk)
        .padding(.horizontal, 18).frame(height: 40)
        .background(birincil ? Color(red: 46/255, green: 229/255, blue: 157/255).opacity(0.10) : Color.clear, in: sekil)
        .overlay(sekil.strokeBorder(birincil ? Color(red: 46/255, green: 229/255, blue: 157/255).opacity(0.40) : Color.white.opacity(0.10), lineWidth: 1))
        .overlay(sekil.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.08), .clear], startPoint: .top, endPoint: .center), lineWidth: 1))
        .shadow(color: birincil ? Color(red: 46/255, green: 229/255, blue: 157/255).opacity(0.20) : .clear, radius: 14)
        .contentShape(sekil)
    }
}

// Sade düzen: defter satırı (ad + sönük zaman; en son açılan yeşil noktalı, hafif yeşile çalar)
struct SadeDefterSatiri: View {
    let ders: Ders
    let zaman: Double?
    let enYeni: Bool
    var body: some View {
        HStack(spacing: 10) {
            if enYeni {
                Circle().fill(Tema.yesil).frame(width: 6, height: 6).shadow(color: Tema.yesil.opacity(0.9), radius: 6)
            } else if ders.klasor == true {
                Image(systemName: "folder").font(.system(size: 13)).foregroundStyle(Tema.soluk)
            }
            Text(ders.baslik).font(.system(size: 16, weight: .medium)).tracking(-0.24).foregroundStyle(Tema.murekkep).lineLimit(1)
            Spacer(minLength: 12)
            if let z = zaman { Text(GecenZaman.yazi(z)).font(.system(size: 13)).monospacedDigit().foregroundStyle(Tema.soluk) }
        }
        .padding(.horizontal, 22).frame(height: 60)
        .background {
            if enYeni { LinearGradient(colors: [Color(red: 46/255, green: 229/255, blue: 157/255).opacity(0.08), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.6, y: 0.5)) }
        }
        .contentShape(Rectangle())
    }
}

/// "14 dk", "3 sa", "dün", "4 gün", "2 hafta", "3 ay"; once: true → "14 dk önce", "az önce"
enum GecenZaman {
    static func yazi(_ ms: Double, once: Bool = false) -> String {
        let sn = max(0, (Zaman.simdi - ms) / 1000)
        let dk = Int(sn / 60), sa = Int(sn / 3600), gun = Int(sn / 86400)
        let y: String
        if dk < 1 { return once ? "az önce" : "şimdi" }
        else if dk < 60 { y = "\(dk) dk" }
        else if sa < 24 { y = "\(sa) sa" }
        else if gun == 1 { return "dün" }
        else if gun < 7 { y = "\(gun) gün" }
        else if gun < 30 { y = "\(gun / 7) hafta" }
        else if gun < 365 { y = "\(gun / 30) ay" }
        else { y = "\(gun / 365) yıl" }
        return once ? y + " önce" : y
    }
}

struct KitapKarti: View {
    @EnvironmentObject var icerik: IcerikYonetici
    let ders: Ders; let sira: Int
    var body: some View {
        let partlar = ders.bolumler.flatMap { $0.partlar }
        let biten = partlar.filter { icerik.ilerleme[$0.id]?.durum == "bitti" }.count
        VStack(alignment: .leading, spacing: 12) {
            KitapKapagi(ders: ders, sira: sira)
            // İlerleme çubuğu yalnız hazır kitaplarda; kendi kitaplarda bitti/ilerleme yok
            if !ders.id.hasPrefix("k-") { IlerlemeCubugu(biten: biten, toplam: partlar.count) }
        }
    }
}

// Sol panel: "İnsan Fizyolojisi · Silverthorn / Bölüm 1 Fizyolojiye giriş" + part listesi (kalınan part beyaz satır)
struct BolumPaneli: View {
    @EnvironmentObject var icerik: IcerikYonetici
    let devam: DevamYeri
    let ac: (PartOzet) -> Void
    var body: some View {
        let partlar = devam.bolum.partlar
        let biten = partlar.filter { icerik.ilerleme[$0.id]?.durum == "bitti" }.count
        let ustYazi = [devam.ders.baslik, devam.ders.kaynak].compactMap { $0 }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(ustYazi).font(Tema.yazi(13)).foregroundStyle(Tema.soluk)
                    Text("Bölüm \(devam.bolum.no)").font(Tema.baslik(30, .semibold)).foregroundStyle(Tema.murekkep)
                    Text(devam.bolum.baslik).font(Tema.baslik(30, .semibold)).foregroundStyle(Tema.murekkep).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                IlerlemeHalkasi(biten: biten, toplam: partlar.count)
            }
            .padding(.bottom, 14)
            ForEach(partlar) { p in satir(p) }
        }
        .padding(.horizontal, 22).padding(.vertical, 26)
        .camYuzey(34)
    }

    private func satir(_ p: PartOzet) -> some View {
        let durum = icerik.ilerleme[p.id]?.durum
        let bu = p.id == devam.part?.id
        return Button { ac(p) } label: {
            HStack(spacing: 16) {
                DurumDairesi(durum: durum, no: p.no, boy: 32, vurgulu: bu)
                Text(p.baslik).font(Tema.baslik(19, .medium)).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                satirSonu(p, durum: durum, bu: bu)
            }
            .padding(.horizontal, 16).padding(.vertical, 13)
            .foregroundStyle(bu ? Tema.kartYazi : Tema.murekkep)
            .background(bu ? Tema.kart : Color.clear, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: bu ? Color.black.opacity(0.28) : Color.clear, radius: 14, x: 0, y: 8)
            .opacity(durum == "bitti" && !bu ? 0.78 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!p.hazir).accessibilityIdentifier(bu ? "devam" : p.id)
    }

    @ViewBuilder private func satirSonu(_ p: PartOzet, durum: String?, bu: Bool) -> some View {
        if bu {
            HStack(spacing: 4) {
                Text("kalınan yer")
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
            }
            .font(Tema.yazi(12.5, .bold)).foregroundStyle(Tema.vurgu)
        } else if !p.hazir {
            Text("yazılıyor").font(Tema.yazi(12.5)).foregroundStyle(Tema.soluk)
        } else if durum == "bitti" {
            Text("tamamlandı").font(Tema.yazi(12.5)).foregroundStyle(Tema.soluk)
        }
    }
}

// Vurgulu satır beyaz kart olur, diğerleri cam
struct CamSartli: ViewModifier {
    let etkin: Bool
    let yaricap: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if etkin { content.camYuzey(yaricap) } else { content }
    }
}

struct KitapEkrani: View {
    @EnvironmentObject var icerik: IcerikYonetici
    private let ilk: Ders
    let ac: (PartOzet) -> Void
    @State private var adIstegi: AdIstegi?
    @State private var silIstegi: SilIstegi?
    @State private var pdfSec = false
    @State private var tasiIstegi: TasiIstegi?
    init(ders: Ders, ac: @escaping (PartOzet) -> Void) { ilk = ders; self.ac = ac }
    private var klasorMu: Bool { ilk.klasor == true || ders.klasor == true }
    private var duzOgeler: [PartOzet] { ders.bolumler.first { $0.no == 0 }?.partlar ?? [] }
    private var altKlasorler: [Bolum] { ders.bolumler.filter { $0.no != 0 } }
    private var ders: Ders { icerik.dersler.first { $0.id == ilk.id } ?? ilk }   // kendi kitaplar değişince güncel hâli
    private var kendi: Bool { ilk.id.hasPrefix("k-") }
    var body: some View {
        Group { if Duzen.sade { sadeGovde } else { kartGovde } }
        .background(Atmosfer())
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .adSorusu($adIstegi).silOnayi($silIstegi).tasiSayfasi($tasiIstegi)
        .fileImporter(isPresented: $pdfSec, allowedContentTypes: [.pdf], onCompletion: pdfAl)
    }

    // MARK: Sade (R11): ortada başlık + tek camsı listede satırlar; kapak, istatistik kartı, açıklama yok
    private var sadeGovde: some View {
        let partlar = ders.bolumler.flatMap { $0.partlar }
        let biten = partlar.filter { icerik.ilerleme[$0.id]?.durum == "bitti" }.count
        let ogeSayisi = duzOgeler.count + altKlasorler.flatMap { $0.partlar }.count
        let alt: String = klasorMu ? "klasör." : (ders.kaynak.map { $0 + "." } ?? "bölümler.")
        let not: String? = klasorMu ? "\(ogeSayisi) öğe" : (kendi ? nil : "\(biten) / \(partlar.count) part")
        return SadeSayfa(geri: "Defterler", ust: ders.baslik, alt: alt, not: not) {
            if klasorMu { sadeKlasor } else { sadeBolumler }
        }
    }
    private var ekleMenusuSade: some View {
        Menu {
            Button { yeniOge("cizgili") } label: { Label("Çizgili defter", systemImage: "line.3.horizontal") }
            Button { yeniOge("kareli") } label: { Label("Kareli defter", systemImage: "squareshape.split.3x3") }
            Button { yeniOge("noktali") } label: { Label("Noktalı defter", systemImage: "circle.grid.3x3") }
            Button { yeniOge("duz") } label: { Label("Düz defter", systemImage: "doc") }
            Button { pdfSec = true } label: { Label("PDF ekle", systemImage: "square.and.arrow.down") }
            Divider()
            Button { adIstegi = AdIstegi(baslik: "Yeni alt klasör", ilk: "") { icerik.bolumEkle(ders.id, $0) } } label: { Label("Alt klasör", systemImage: "folder.badge.plus") }
        } label: { SadeArti() }
        .accessibilityIdentifier("klasorEkle")
    }
    private var sadeKlasor: some View {
        SadeKutu(baslik: "İçindekiler · \(duzOgeler.count + altKlasorler.count)") { ekleMenusuSade } icerik: {
            if duzOgeler.isEmpty && altKlasorler.isEmpty { SadeBos(yazi: "Boş") }
            ForEach(Array(altKlasorler.enumerated()), id: \.element.id) { i, b in
                NavigationLink(value: BolumSecimi(ders: ders, bolum: b)) {
                    SadeSatir(simge: "folder", ad: b.baslik, sag: "\(b.partlar.count) öğe", ayirici: i > 0)
                }
                .buttonStyle(.plain).accessibilityIdentifier("altklasor-\(b.no)")
                .contextMenu {
                    Button { adIstegi = AdIstegi(baslik: "Alt klasörün adı", ilk: b.baslik) { icerik.bolumAdi(ders.id, b.no, $0) } } label: { Label("Adı değiştir", systemImage: "pencil") }
                    Button(role: .destructive) { silIstegi = SilIstegi(ad: b.baslik) { icerik.bolumSil(ders.id, b.no) } } label: { Label("Sil", systemImage: "trash") }
                }
            }
            ForEach(Array(duzOgeler.enumerated()), id: \.element.id) { i, p in
                SadePartSatiri(part: p, ac: ac, ayirici: i > 0 || !altKlasorler.isEmpty)
                    .contextMenu {
                        Button { adIstegi = AdIstegi(baslik: "Adı", ilk: p.baslik) { icerik.partAdi(ders.id, 0, p.id, $0) } } label: { Label("Adı değiştir", systemImage: "pencil") }
                        TasiDugmesi { tasiIstegi = TasiIstegi(partId: p.id, dersId: ders.id, bolumNo: 0, ad: p.baslik) }
                        Button(role: .destructive) { silIstegi = SilIstegi(ad: p.baslik) { icerik.partSil(ders.id, 0, p.id) } } label: { Label("Sil", systemImage: "trash") }
                    }
            }
        }
    }
    private var sadeBolumler: some View {
        let devamNo: Int? = kendi ? nil : DevamYeri.bul(icerik)?.bolum.no
        return SadeKutu(baslik: "Bölümler · \(ders.bolumler.count)") {
            if kendi {
                Button { adIstegi = AdIstegi(baslik: "Yeni bölüm", ilk: "Bölüm \((ders.bolumler.map { $0.no }.max() ?? 0) + 1)") { icerik.bolumEkle(ders.id, $0) } } label: { SadeArti() }
                    .buttonStyle(.plain).accessibilityIdentifier("bolumEkle")
            }
        } icerik: {
            ForEach(Array(ders.bolumler.enumerated()), id: \.element.id) { i, b in
                let bit = b.partlar.filter { icerik.ilerleme[$0.id]?.durum == "bitti" }.count
                NavigationLink(value: BolumSecimi(ders: ders, bolum: b)) {
                    SadeSatir(no: "\(b.no)", ad: b.baslik, sag: kendi ? "\(b.partlar.count) part" : "\(bit) / \(b.partlar.count)", vurgulu: b.no == devamNo, ayirici: i > 0)
                }
                .buttonStyle(.plain).accessibilityIdentifier("bolum-\(b.no)")
                .contextMenu {
                    if kendi {
                        Button { adIstegi = AdIstegi(baslik: "Bölümün adı", ilk: b.baslik) { icerik.bolumAdi(ders.id, b.no, $0) } } label: { Label("Adı değiştir", systemImage: "pencil") }
                        Button(role: .destructive) { silIstegi = SilIstegi(ad: b.baslik) { icerik.bolumSil(ders.id, b.no) } } label: { Label("Sil", systemImage: "trash") }
                    }
                }
            }
        }
    }

    private var kartGovde: some View {
        GeometryReader { g in
            let genis = g.size.width > 900
            let partlar = ders.bolumler.flatMap { $0.partlar }
            let biten = partlar.filter { icerik.ilerleme[$0.id]?.durum == "bitti" }.count
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    HStack { GeriDugmesi(ad: "Kitaplar"); Spacer() }
                    if genis {
                        HStack(alignment: .top, spacing: 44) {
                            sol(biten: biten, toplam: partlar.count).frame(width: 300)
                            bolumler
                        }
                    } else {
                        sol(biten: biten, toplam: partlar.count).frame(maxWidth: 420, alignment: .leading)
                        bolumler
                    }
                }
                .padding(.horizontal, genis ? 54 : 26).padding(.vertical, 30)
            }
        }
    }
    private func yeniOge(_ desen: String) {
        adIstegi = AdIstegi(baslik: "Yeni defter", ilk: "") { icerik.partEkle(ders.id, 0, ad: $0, desen: desen) }
    }
    private func pdfAl(_ sonuc: Result<URL, Error>) {
        guard case .success(let u) = sonuc else { return }
        let eris = u.startAccessingSecurityScopedResource()
        defer { if eris { u.stopAccessingSecurityScopedResource() } }
        icerik.partEkle(ders.id, 0, ad: u.deletingPathExtension().lastPathComponent, pdf: u)
    }

    private func sol(biten: Int, toplam: Int) -> some View {
        let yuzde: Int = toplam > 0 ? Int((Double(biten) / Double(toplam) * 100).rounded()) : 0
        return VStack(alignment: .leading, spacing: 18) {
            KitapKapagi(ders: ders, sira: 0)
            VStack(alignment: .leading, spacing: 6) {
                Text(ders.baslik).font(Tema.baslik(34, .semibold)).foregroundStyle(Tema.murekkep).fixedSize(horizontal: false, vertical: true)
                if let k = ders.kaynak { Text(k).font(Tema.yazi(14)).foregroundStyle(Tema.soluk) }
                if klasorMu {
                    Text("\(duzOgeler.count + altKlasorler.flatMap { $0.partlar }.count) öğe · \(altKlasorler.count) alt klasör").font(Tema.yazi(14)).foregroundStyle(Tema.soluk)
                }
            }
            if !kendi {
                HStack(spacing: 12) {
                    istatistik("%\(yuzde)", "kitap ilerlemesi")
                    istatistik("\(biten) / \(toplam)", "part bitti")
                }
            }
        }
    }

    private func istatistik(_ sayi: String, _ ad: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(sayi).font(Tema.baslik(22, .semibold)).foregroundStyle(Tema.murekkep).monospacedDigit()
            Text(ad).font(Tema.yazi(12)).foregroundStyle(Tema.soluk)
        }
        .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading).camYuzey(20)
    }

    @ViewBuilder private var bolumler: some View {
        if klasorMu { klasorIcerik } else { bolumListesi }
    }

    // Kendi klasörü: alt klasörler + doğrudan öğeler (defter / PDF). Bölüm/part katmanı zorunlu değil.
    private var klasorIcerik: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Etiket(yazi: "İçindekiler")
                Spacer()
                Menu {
                    Button { yeniOge("cizgili") } label: { Label("Çizgili defter", systemImage: "line.3.horizontal") }
                    Button { yeniOge("kareli") } label: { Label("Kareli defter", systemImage: "squareshape.split.3x3") }
                    Button { yeniOge("noktali") } label: { Label("Noktalı defter", systemImage: "circle.grid.3x3") }
                    Button { yeniOge("duz") } label: { Label("Düz defter", systemImage: "doc") }
                    Button { pdfSec = true } label: { Label("PDF ekle", systemImage: "square.and.arrow.down") }
                    Divider()
                    Button { adIstegi = AdIstegi(baslik: "Yeni alt klasör", ilk: "") { icerik.bolumEkle(ders.id, $0) } } label: { Label("Alt klasör", systemImage: "folder.badge.plus") }
                } label: { EkleDugmesi(ad: "Ekle") }
                    .accessibilityIdentifier("klasorEkle")
            }
            if duzOgeler.isEmpty && altKlasorler.isEmpty {
                Text("Klasör boş. Sağ üstteki Ekle'den defter, PDF ya da alt klasör ekleyebilirsin.")
                    .font(Tema.yazi(15)).foregroundStyle(Tema.soluk)
                    .padding(24).frame(maxWidth: .infinity, alignment: .leading).camYuzey(24)
            }
            ForEach(altKlasorler) { b in
                NavigationLink(value: BolumSecimi(ders: ders, bolum: b)) { AltKlasorSatiri(bolum: b) }
                    .buttonStyle(.plain).accessibilityIdentifier("altklasor-\(b.no)")
                    .contextMenu {
                        Button { adIstegi = AdIstegi(baslik: "Alt klasörün adı", ilk: b.baslik) { icerik.bolumAdi(ders.id, b.no, $0) } } label: { Label("Adı değiştir", systemImage: "pencil") }
                        Button(role: .destructive) { silIstegi = SilIstegi(ad: b.baslik) { icerik.bolumSil(ders.id, b.no) } } label: { Label("Sil", systemImage: "trash") }
                    }
            }
            if !duzOgeler.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 16, alignment: .top)], spacing: 16) {
                    ForEach(duzOgeler) { p in
                        PartKarti(part: p, ac: ac)
                            .contextMenu {
                                Button { adIstegi = AdIstegi(baslik: "Adı", ilk: p.baslik) { icerik.partAdi(ders.id, 0, p.id, $0) } } label: { Label("Adı değiştir", systemImage: "pencil") }
                                TasiDugmesi { tasiIstegi = TasiIstegi(partId: p.id, dersId: ders.id, bolumNo: 0, ad: p.baslik) }
                                Button(role: .destructive) { silIstegi = SilIstegi(ad: p.baslik) { icerik.partSil(ders.id, 0, p.id) } } label: { Label("Sil", systemImage: "trash") }
                            }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var bolumListesi: some View {
        let devamNo: Int? = DevamYeri.bul(icerik)?.bolum.no
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Etiket(yazi: "Bölümler")
                Spacer()
                if kendi {
                    Button { adIstegi = AdIstegi(baslik: "Yeni bölüm", ilk: "Bölüm \((ders.bolumler.map { $0.no }.max() ?? 0) + 1)") { icerik.bolumEkle(ders.id, $0) } } label: { EkleDugmesi(ad: "Bölüm ekle") }
                        .buttonStyle(.plain).accessibilityIdentifier("bolumEkle")
                } else {
                    Text("\(ders.bolumler.count) bölüm").font(Tema.yazi(13)).foregroundStyle(Tema.soluk)
                }
            }
            ForEach(ders.bolumler) { b in
                NavigationLink(value: BolumSecimi(ders: ders, bolum: b)) { BolumSatiri(bolum: b, vurgulu: b.no == devamNo) }
                    .buttonStyle(.plain).accessibilityIdentifier("bolum-\(b.no)")
                    .contextMenu {
                        if kendi {
                            Button { adIstegi = AdIstegi(baslik: "Bölümün adı", ilk: b.baslik) { icerik.bolumAdi(ders.id, b.no, $0) } } label: { Label("Adı değiştir", systemImage: "pencil") }
                            Button(role: .destructive) { silIstegi = SilIstegi(ad: b.baslik) { icerik.bolumSil(ders.id, b.no) } } label: { Label("Sil", systemImage: "trash") }
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AltKlasorSatiri: View {
    let bolum: Bolum
    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: "folder").font(.system(size: 26, weight: .light)).foregroundStyle(Tema.soluk).frame(width: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(bolum.baslik).font(Tema.baslik(21, .semibold)).multilineTextAlignment(.leading)
                Text("\(bolum.partlar.count) öğe").font(Tema.yazi(13)).foregroundStyle(Tema.soluk)
            }
            Spacer(minLength: 10)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Tema.soluk)
        }
        .padding(.horizontal, 22).padding(.vertical, 18)
        .foregroundStyle(Tema.murekkep)
        .camYuzey(24)
        .contentShape(Rectangle())
    }
}

struct BolumSatiri: View {
    @EnvironmentObject var icerik: IcerikYonetici
    let bolum: Bolum
    let vurgulu: Bool
    var body: some View {
        let biten = bolum.partlar.filter { icerik.ilerleme[$0.id]?.durum == "bitti" }.count
        HStack(spacing: 20) {
            Text("\(bolum.no)").font(Tema.baslik(34, .light)).foregroundStyle(vurgulu ? Tema.vurgu : Tema.soluk).frame(width: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(bolum.baslik).font(Tema.baslik(21, .semibold)).multilineTextAlignment(.leading)
                Text("\(bolum.partlar.count) part").font(Tema.yazi(13)).foregroundStyle(vurgulu ? Tema.kartYazi.opacity(0.65) : Tema.soluk)
            }
            Spacer(minLength: 10)
            VStack(alignment: .trailing, spacing: 8) {
                Text("\(biten) / \(bolum.partlar.count) part").font(Tema.yazi(13, .semibold)).foregroundStyle(vurgulu ? Tema.vurgu : Tema.soluk)
                IlerlemeCubugu(biten: biten, toplam: bolum.partlar.count, etiketGoster: false).frame(width: 120)
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 18)
        .foregroundStyle(vurgulu ? Tema.kartYazi : Tema.murekkep)
        .background(vurgulu ? Tema.kart : Color.clear, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: vurgulu ? Color.black.opacity(0.28) : Color.clear, radius: 16, x: 0, y: 10)
        .modifier(CamSartli(etkin: !vurgulu, yaricap: 24))
        .contentShape(Rectangle())
    }
}

struct BolumEkrani: View {
    @EnvironmentObject var icerik: IcerikYonetici
    private let ilkDers: Ders, ilkBolum: Bolum
    let ac: (PartOzet) -> Void
    @State private var adIstegi: AdIstegi?
    @State private var silIstegi: SilIstegi?
    @State private var pdfSec = false
    @State private var tasiIstegi: TasiIstegi?
    init(ders: Ders, bolum: Bolum, ac: @escaping (PartOzet) -> Void) { ilkDers = ders; ilkBolum = bolum; self.ac = ac }
    private var ders: Ders { icerik.dersler.first { $0.id == ilkDers.id } ?? ilkDers }
    private var bolum: Bolum { ders.bolumler.first { $0.no == ilkBolum.no } ?? ilkBolum }
    private var kendi: Bool { ilkDers.id.hasPrefix("k-") }
    private var klasorMu: Bool { ders.klasor == true }

    private func yeniPart(_ desen: String) {
        adIstegi = AdIstegi(baslik: "Yeni part", ilk: "Part \((bolum.partlar.map { $0.no }.max() ?? 0) + 1)") { icerik.partEkle(ders.id, bolum.no, ad: $0, desen: desen) }
    }
    private func pdfAl(_ sonuc: Result<URL, Error>) {
        guard case .success(let u) = sonuc else { return }
        let eris = u.startAccessingSecurityScopedResource()
        defer { if eris { u.stopAccessingSecurityScopedResource() } }
        icerik.partEkle(ders.id, bolum.no, ad: u.deletingPathExtension().lastPathComponent, pdf: u)
    }
    private var ekleMenusu: some View {
        Menu {
            Button { yeniPart("cizgili") } label: { Label("Çizgili sayfa", systemImage: "line.3.horizontal") }
            Button { yeniPart("kareli") } label: { Label("Kareli sayfa", systemImage: "squareshape.split.3x3") }
            Button { yeniPart("noktali") } label: { Label("Noktalı sayfa", systemImage: "circle.grid.3x3") }
            Button { yeniPart("duz") } label: { Label("Düz sayfa", systemImage: "doc") }
            Divider()
            Button { pdfSec = true } label: { Label("PDF içe aktar", systemImage: "square.and.arrow.down") }
        } label: { EkleDugmesi(ad: klasorMu ? "Ekle" : "Part ekle") }
        .accessibilityIdentifier("partEkle")
    }
    var body: some View {
        Group { if Duzen.sade { sadeGovde } else { kartGovde } }
        .background(Atmosfer())
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .adSorusu($adIstegi).silOnayi($silIstegi).tasiSayfasi($tasiIstegi)
        .fileImporter(isPresented: $pdfSec, allowedContentTypes: [.pdf], onCompletion: pdfAl)
    }

    private var sadeGovde: some View {
        let biten = bolum.partlar.filter { icerik.ilerleme[$0.id]?.durum == "bitti" }.count
        let not: String = klasorMu ? "\(bolum.partlar.count) öğe" : (kendi ? "\(bolum.partlar.count) part" : "\(biten) / \(bolum.partlar.count) part")
        return SadeSayfa(geri: ders.baslik, ust: bolum.baslik, alt: klasorMu ? "klasör." : "bölüm \(bolum.no).", not: not) {
            SadeKutu(baslik: (klasorMu ? "İçindekiler · " : "Partlar · ") + "\(bolum.partlar.count)") {
                if kendi { sadeEkle }
            } icerik: {
                if bolum.partlar.isEmpty { SadeBos(yazi: "Boş") }
                ForEach(Array(bolum.partlar.enumerated()), id: \.element.id) { i, p in
                    SadePartSatiri(part: p, ac: ac, ayirici: i > 0)
                        .contextMenu {
                            if kendi {
                                Button { adIstegi = AdIstegi(baslik: "Adı", ilk: p.baslik) { icerik.partAdi(ders.id, bolum.no, p.id, $0) } } label: { Label("Adı değiştir", systemImage: "pencil") }
                                TasiDugmesi { tasiIstegi = TasiIstegi(partId: p.id, dersId: ders.id, bolumNo: bolum.no, ad: p.baslik) }
                                Button(role: .destructive) { silIstegi = SilIstegi(ad: p.baslik) { icerik.partSil(ders.id, bolum.no, p.id) } } label: { Label("Sil", systemImage: "trash") }
                            }
                        }
                }
            }
        }
    }
    private var sadeEkle: some View {
        Menu {
            Button { yeniPart("cizgili") } label: { Label("Çizgili sayfa", systemImage: "line.3.horizontal") }
            Button { yeniPart("kareli") } label: { Label("Kareli sayfa", systemImage: "squareshape.split.3x3") }
            Button { yeniPart("noktali") } label: { Label("Noktalı sayfa", systemImage: "circle.grid.3x3") }
            Button { yeniPart("duz") } label: { Label("Düz sayfa", systemImage: "doc") }
            Divider()
            Button { pdfSec = true } label: { Label("PDF içe aktar", systemImage: "square.and.arrow.down") }
        } label: { SadeArti() }
        .accessibilityIdentifier("partEkle")
    }

    private var kartGovde: some View {
        let biten = bolum.partlar.filter { icerik.ilerleme[$0.id]?.durum == "bitti" }.count
        return ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack { GeriDugmesi(ad: ders.baslik); Spacer(); if kendi { ekleMenusu } }
                HStack(alignment: .bottom, spacing: 26) {
                    if klasorMu {
                        Image(systemName: "folder").font(.system(size: 72, weight: .ultraLight)).foregroundStyle(Tema.soluk)
                    } else {
                        Text("\(bolum.no)").font(Tema.baslik(120, .ultraLight)).foregroundStyle(Tema.soluk).minimumScaleFactor(0.5)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(bolum.baslik).font(Tema.baslik(44, .semibold)).foregroundStyle(Tema.murekkep).fixedSize(horizontal: false, vertical: true)
                        if klasorMu {
                            Text("\(ders.baslik) · \(bolum.partlar.count) öğe").font(Tema.yazi(15)).foregroundStyle(Tema.soluk)
                        } else {
                            Text("Bölüm \(bolum.no) · \(bolum.partlar.count) part").font(Tema.yazi(15)).foregroundStyle(Tema.soluk)
                            IlerlemeCubugu(biten: biten, toplam: bolum.partlar.count, etiketGoster: false).frame(maxWidth: 300).padding(.top, 6)
                        }
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 16, alignment: .top)], spacing: 16) {
                    ForEach(bolum.partlar) { p in
                        PartKarti(part: p, ac: ac)
                            .contextMenu {
                                if kendi {
                                    Button { adIstegi = AdIstegi(baslik: "Part'ın adı", ilk: p.baslik) { icerik.partAdi(ders.id, bolum.no, p.id, $0) } } label: { Label("Adı değiştir", systemImage: "pencil") }
                                    TasiDugmesi { tasiIstegi = TasiIstegi(partId: p.id, dersId: ders.id, bolumNo: bolum.no, ad: p.baslik) }
                                    Button(role: .destructive) { silIstegi = SilIstegi(ad: p.baslik) { icerik.partSil(ders.id, bolum.no, p.id) } } label: { Label("Sil", systemImage: "trash") }
                                }
                            }
                    }
                }
            }
            .padding(.horizontal, 54).padding(.vertical, 30)
        }
    }
}

struct PartKarti: View {
    @EnvironmentObject var icerik: IcerikYonetici
    let part: PartOzet
    let ac: (PartOzet) -> Void
    var body: some View {
        let durum = icerik.ilerleme[part.id]?.durum
        let bu = durum == "yarim"
        let sag: String = part.hazir ? (durum == "bitti" ? "tamamlandı" : (bu ? "kalınan yer" : "")) : "yazılıyor"
        return Button { ac(part) } label: {
            HStack(spacing: 18) {
                if part.id.hasPrefix("k-") {
                    ZStack {
                        Circle().strokeBorder(Tema.soluk, lineWidth: 1.5)
                        Image(systemName: KendiDepo.meta[part.id]?.pdf == true ? "doc.richtext" : "note.text").font(.system(size: 18, weight: .regular)).foregroundStyle(Tema.soluk)
                    }.frame(width: 44, height: 44)
                } else {
                    DurumDairesi(durum: durum, no: part.no, boy: 44, vurgulu: bu)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(part.baslik).font(Tema.baslik(21, .semibold)).multilineTextAlignment(.leading)
                    if let n = PartBilgisi.bolumSayisi(part.id) {
                        Text(part.id.hasPrefix("k-") ? "\(n) sayfa" : "\(n) bölüm başlığı").font(Tema.yazi(12.5)).foregroundStyle(bu ? Tema.kartYazi.opacity(0.65) : Tema.soluk)
                    }
                }
                Spacer(minLength: 8)
                Text(sag).font(Tema.yazi(12.5, bu ? .bold : .regular)).foregroundStyle(bu ? Tema.vurgu : Tema.soluk)
            }
            .padding(.horizontal, 22).padding(.vertical, 22).frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
            .foregroundStyle(bu ? Tema.kartYazi : Tema.murekkep)
            .background(bu ? Tema.kart : Color.clear, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .shadow(color: bu ? Color.black.opacity(0.28) : Color.clear, radius: 16, x: 0, y: 10)
            .modifier(CamSartli(etkin: !bu, yaricap: 26))
            .opacity(part.hazir ? 1 : 0.6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!part.hazir).accessibilityIdentifier(part.id)
    }
}

struct AyarEkrani: View {
    @EnvironmentObject var icerik: IcerikYonetici
    @EnvironmentObject var senkron: Senkron
    @Environment(\.dismiss) private var kapat
    @AppStorage("tema") private var tema = TemaSecimi.otomatik.rawValue
    @AppStorage(Duzen.anahtar) private var duzen = "sade"
    @ObservedObject private var yedek = Yedek.ortak
    @State private var klasorSecimi = false
    @State private var geriOnay = false
    @State private var anahtar = ""
    @State private var tani: [String] = Tani.kayitlar
    var body: some View {
        NavigationStack {
            Form {
                Section("Görünüm") {
                    Picker("Düzen", selection: $duzen) {
                        Text("Sade").tag("sade")
                        Text("Kartlar").tag("kartlar")
                    }
                    .pickerStyle(.segmented).accessibilityIdentifier("duzenSecimi")
                    if duzen != "sade" {
                        Picker("Tema", selection: $tema) {
                            ForEach(TemaSecimi.allCases) { t in Text(t.ad).tag(t.rawValue) }
                        }
                        .pickerStyle(.segmented)
                    }
                }
                .listRowBackground(Tema.satir)
                Section("Eşitleme") {
                    LabeledContent("Durum", value: senkron.durum)
                    Button("Şimdi eşitle") { Task { await icerik.indir(); await senkron.hepsi() } }
                }
                .listRowBackground(Tema.satir)
                Section("Yedek") {
                    LabeledContent("Klasör", value: yedek.klasorVar ? yedek.klasorAdi : "seçilmedi")
                    if yedek.klasorVar, yedek.bulutta == false {
                        Text("Bu klasör iCloud Drive içinde görünmüyor. iPad bozulur ya da kaybolursa yedek de gidebilir. Dosyalar → iCloud Drive içinde bir klasör seçmeni öneririm.")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    Button(yedek.klasorVar ? "Yedek klasörünü değiştir" : "Yedek klasörü seç") { klasorSecimi = true }
                        .accessibilityIdentifier("yedekKlasorSec")
                    if yedek.klasorVar {
                        Button("Şimdi yedekle") { yedek.simdi() }.disabled(yedek.calisiyor)
                        Button("Yedekten geri yükle") { geriOnay = true }.disabled(yedek.calisiyor)
                    }
                    if !yedek.durum.isEmpty { Text(yedek.durum).font(.footnote).foregroundStyle(.secondary) }
                    if !Duzen.sade {
                        Text("Kendi kitapların, çizimlerin ve notların seçtiğin klasöre kopyalanır; kaydettikçe ve uygulamadan çıkarken kendiliğinden güncellenir. Hazır kitaplar internetten yeniden iner.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Tema.satir)
                Section("Çevrimdışı kopya") {
                    Text(icerik.indirme.isEmpty ? (UserDefaults.standard.string(forKey: "indirme") ?? "Henüz indirilmedi; internet olunca kendiliğinden iner.") : icerik.indirme)
                }
                .listRowBackground(Tema.satir)
                Section("Anahtar") {
                    SecureField("Yeni anahtar", text: $anahtar).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Kaydet") { Ayar.anahtar = anahtar; anahtar = ""; Task { await icerik.indir() } }.disabled(anahtar.isEmpty)
                }
                .listRowBackground(Tema.satir)
                Section("Tanı kaydı") {
                    if tani.isEmpty { Text("Kayıt yok").foregroundStyle(.secondary) }
                    ForEach(tani, id: \.self) { Text($0).font(.caption.monospaced()) }
                    if !tani.isEmpty { Button("Kaydı temizle", role: .destructive) { Tani.temizle(); tani = [] } }
                }
                .listRowBackground(Tema.satir)
            }
            .scrollContentBackground(Duzen.sade ? .hidden : .automatic)
            .background { if Duzen.sade { SadeDuman() } }
            .navigationTitle("Ayarlar")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Bitti") { kapat() } } }
            .fileImporter(isPresented: $klasorSecimi, allowedContentTypes: [.folder], onCompletion: yedek.klasorSec)
            .alert("Yedekten geri yüklensin mi?", isPresented: $geriOnay) {
                Button("Geri yükle") { yedek.geriYukle() }
                Button("Vazgeç", role: .cancel) {}
            } message: { Text("Yedekteki kitaplar ve notlar cihaza eklenir. Cihazdaki daha yeni çalışmalar silinmez.") }
        }
    }
}
