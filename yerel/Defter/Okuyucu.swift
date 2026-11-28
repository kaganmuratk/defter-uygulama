import UIKit
import PDFKit
import PencilKit
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// Okuyucu: part PDF'i (PDFKit) + her sayfanın üstünde PencilKit tuvali (PDFPageOverlayViewProvider).
// Yakınlaştırma, kaydırma, avuç reddi, kalem türleri/renk/kalınlık/silgi (PKToolPicker) Apple'dan hazır gelir.
// Kullanıcı verisi (çizimler, yapışkan notlar, eklenen sayfalar) PartKaydi'nde; çıkarken "kaydedilsin mi?" sorulur,
// arada taslak dosyasına yazılır (uygulama kapansa da kaybolmaz).
final class OkuyucuKontrol: UIViewController, PDFPageOverlayViewProvider, PKCanvasViewDelegate, UIPencilInteractionDelegate {
    let partOzet: PartOzet
    let part: Part
    var kapat: (() -> Void)?
    var atla: ((String, String) -> Void)?      // (partId, hedef): başka part'taki şekle/tabloya geç
    var acilisHedefi: String?                  // açılır açılmaz gidilecek şekil/tablo adı
    var yanYana: (() -> Void)?                 // "Yan yana aç": ikinci bir sayfa/kitap seçtirir (yalnız ana okuyucuda)
    var ikinciBolme = false                    // yan yana görünümün ikinci bölmesi: "Geri" yerine "Kapat"

    private let pdfView = PDFView()
    private let ustCubuk = UIView()
    private let baslikEtiket = UILabel()
    private let yukleniyor = UIActivityIndicatorView(style: .large)
    private let kalemCubugu = KalemCubugu()
    private var sayfalar: [SayfaBilgi] = []                  // belge sırasıyla
    private var anahtarlar: [ObjectIdentifier: String] = [:]  // PDFPage → sayfa anahtarı
    private var katmanlar: [String: SayfaKatmani] = [:]       // görünen sayfaların katmanları
    private var kayit = PartKaydi()
    private var kirli = false { didSet { kaydetDugmesi.isEnabled = kirli; kaydetDugmesi.alpha = kirli ? 1 : 0.45 } }
    private var notlarGizli = false
    private var paletAcik = true
    private var taslakIsi: DispatchWorkItem?
    private let kendiGeriAlma = UndoManager()
    private let panel = PanelModeli()
    private lazy var panelKontrol = UIHostingController(rootView: OkuyucuPaneli(model: panel))
    private var panelGenislik: NSLayoutConstraint?
    private var panelAcik = false
    override var undoManager: UndoManager? { kendiGeriAlma }

    // Pencil: çift dokunuş/sıkıştırma ile silgiye geçilmişse kalem ekrandan kalkınca önceki araca dön (Kağan'ın istediği davranış)
    private var ciftDokunusSilgisi = false
    private var oncekiArac: KalemCubugu.Arac = .kalem

    private lazy var kaldimDugmesi = ikonDugme("bookmark", ad: "Burada kaldım") { [weak self] in self?.kaldimDegistir() }
    private lazy var kaydetDugmesi = ustDugme("Kaydet", sembol: nil) { [weak self] in self?.kaydet() }

    init(partOzet: PartOzet, part: Part) {
        self.partOzet = partOzet; self.part = part
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tema.zeminUI
        let atmosfer = UIHostingController(rootView: Atmosfer())
        addChild(atmosfer)
        atmosfer.view.translatesAutoresizingMaskIntoConstraints = false
        atmosfer.view.backgroundColor = .clear
        view.insertSubview(atmosfer.view, at: 0)
        NSLayoutConstraint.activate([
            atmosfer.view.topAnchor.constraint(equalTo: view.topAnchor), atmosfer.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            atmosfer.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), atmosfer.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        atmosfer.didMove(toParent: self)
        kurUstCubuk()
        kurPanel()
        kurPdf()
        kurBitirDugmesi()
        kaldimDugmesiniGuncelle()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (k: OkuyucuKontrol, _: UITraitCollection) in
            k.pilKenarlari()
        }
        yukleniyor.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(yukleniyor)
        NSLayoutConstraint.activate([yukleniyor.centerXAnchor.constraint(equalTo: view.centerXAnchor), yukleniyor.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
        yukleniyor.startAnimating()
        let kalem = UIPencilInteraction()
        kalem.delegate = self
        view.addInteraction(kalem)
        kurKalemCubugu()
        Senkron.ortak.acikPartlar.insert(part.id)
        NotificationCenter.default.addObserver(self, selector: #selector(noktaKaydet), name: UIApplication.willResignActiveNotification, object: nil)
    }

    private var yukleBasladi = false
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        noktaKaydet()
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Bölme kapatılınca (yan yana görünüm) ya da ekran gidince: değişiklik kaybolmasın, part "açık" sayılmasın
        if kirli { kaydet(sessiz: true) }
        Senkron.ortak.acikPartlar.remove(part.id)
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Senkron.ortak.acikPartlar.insert(part.id)
        paletiGoster(paletAcik)
        // Part'ı açarken kayma animasyonu akıcı olsun diye PDF yükleme animasyon bittikten sonra başlar
        if !yukleBasladi { yukleBasladi = true; Task { try? await Task.sleep(nanoseconds: 120_000_000); await yukle() } }
    }

    // MARK: Yükleme
    private func yukle() async {
        // Önce taslak (önceki oturum kaydedilmeden kapandıysa), yoksa kalıcı kayıt
        if !Ayar.ornek, let t = Depo.oku(PartKaydi.self, Depo.taslakURL(part.id)) { kayit = t; kirli = true }
        else { kayit = Ayar.ornek ? PartKaydi() : Depo.partKaydi(part.id); kirli = false }
        guard let uretilen = await PdfUretici.ortak.belge(part) else {
            yukleniyor.stopAnimating()
            hataGoster()
            return
        }
        let (doc, bilgi) = uretilen
        sayfalar = bilgi
        for (i, b) in bilgi.enumerated() { if let p = doc.page(at: i) { anahtarlar[ObjectIdentifier(p)] = b.anahtar } }
        // Eklenen boş sayfaları yerlerine koy (sırayla; bir ek sayfa başka bir ek sayfanın ardından gelebilir)
        for ek in kayit.ekSayfalar { ekSayfaYerlestir(ek, belge: doc) }
        if kendiPart { sayfaDuzeniniUygula(doc) }
        // 2026-11-27 Kağan: "hep en baştan açılıyor". Kök neden: `pdfView.document = doc` hemen ilk sayfa için PDFViewPageChanged
        // gönderiyor, sayfaDegisti() bunu Konum.sonYaz ile kaydedip asıl konumu eziyordu. Hedef önce okunur, geri yüklenene kadar yazılmaz.
        konumHazir = false
        acilisAnahtari = (durum == "yarim" ? Konum.kaldim(part.id) : nil) ?? Konum.son(part.id)
        acilisNoktasi = acilisAnahtari != nil && acilisAnahtari == Konum.son(part.id) ? Konum.nokta(part.id) : nil
        pdfView.document = doc
        // 2026-11-17 Kağan: "sayfa içindeyken birden ilk sayfaya gidiyor". En güçlü aday: ekranın en üst kenarına
        // (durum çubuğu bölgesine) değen el, iOS'un "en başa kaydır" (scrollsToTop) davranışını tetikliyor. Kapatıldı.
        pdfKaydirma?.scrollsToTop = false
        yukleniyor.stopAnimating()
        paneliGuncelle()
        DispatchQueue.main.async { [weak self] in self?.olcekleriAyarla(); self?.kaldigiYereGit() }
    }

    /// Basım başarısız olursa (zaman aşımı vb.) sonsuz yükleme yerine "Tekrar dene"
    private var hataKutusu: UIView?
    private func hataGoster() {
        let e = UILabel(); e.text = "Sayfalar hazırlanamadı."; e.textColor = .secondaryLabel; e.font = Tema.uiArayuz(16, 600)
        var c = UIButton.Configuration.filled(); c.title = "Tekrar dene"; c.cornerStyle = .capsule
        c.baseBackgroundColor = Tema.dolguUI; c.baseForegroundColor = Tema.dolguUstuUI
        let b = UIButton(configuration: c, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.hataKutusu?.removeFromSuperview(); self.hataKutusu = nil
            self.yukleniyor.startAnimating()
            Task { await self.yukle() }
        })
        b.accessibilityIdentifier = "tekrarDene"
        let y = UIStackView(arrangedSubviews: [e, b]); y.axis = .vertical; y.spacing = 14; y.alignment = .center
        y.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(y)
        NSLayoutConstraint.activate([y.centerXAnchor.constraint(equalTo: pdfView.centerXAnchor), y.centerYAnchor.constraint(equalTo: pdfView.centerYAnchor)])
        hataKutusu = y
    }

    private func kaldigiYereGit() {
        bilerekGitti()
        konumHazir = true
        defer { sayfaDegisti() }   // hedef ilk sayfaysa bildirim gelmez: panel/konum yine güncellensin
        if let h = acilisHedefi { acilisHedefi = nil; if hedefeGit(h) { return } }
        // Önce "Burada kaldım" sayfası (işaret duruyorsa), yoksa en son çıkılan sayfa (+ sayfa içi kaydırma noktası)
        if let a = acilisAnahtari, sayfaVarMi(a) {
            if let n = acilisNoktasi, let p = sayfaBul(a) { pdfView.go(to: PDFDestination(page: p, at: n)) } else { sayfayaGit(a) }
            return
        }
        guard let doc = pdfView.document, let sira = IcerikYonetici.ortak.ilerleme[part.id]?.sayfa,
              let i = sayfalar.firstIndex(where: { $0.bolumSira == sira }), let p = doc.page(at: i) else { return }
        pdfView.go(to: p)
    }
    private var konumHazir = false
    private var acilisAnahtari: String?
    private var acilisNoktasi: CGPoint?
    private func sayfaBul(_ anahtar: String) -> PDFPage? {
        guard let doc = pdfView.document else { return nil }
        for i in 0..<doc.pageCount { if let p = doc.page(at: i), anahtarlar[ObjectIdentifier(p)] == anahtar { return p } }
        return nil
    }
    /// Sayfa + sayfa içi görünen üst nokta (çıkarken, bölme kapanırken, uygulama arka plana geçerken)
    @objc private func noktaKaydet() {
        guard konumHazir, let h = pdfView.currentDestination, let p = h.page, let a = anahtarlar[ObjectIdentifier(p)] else { return }
        Konum.noktaYaz(part.id, a, h.point)
    }

    private func olcekleriAyarla() {
        let sigdir = pdfView.scaleFactorForSizeToFit
        guard sigdir > 0 else { return }
        pdfView.minScaleFactor = sigdir * 0.5
        pdfView.maxScaleFactor = sigdir * 5
        pdfView.scaleFactor = sigdir
        sonSigdir = sigdir
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        let oran = pdfView.scaleFactor / max(pdfView.scaleFactorForSizeToFit, 0.01)
        let sayfa = pdfView.currentPage
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self else { return }
            // Yan panel dönüşte kendiliğinden açılıp kapanmaz; yalnız kullanıcı düğmeyle değiştirir
            let sigdir = self.pdfView.scaleFactorForSizeToFit
            self.pdfView.minScaleFactor = sigdir * 0.5
            self.pdfView.maxScaleFactor = sigdir * 5
            self.pdfView.scaleFactor = sigdir * max(oran, 1)
            self.sonSigdir = sigdir
            if let s = sayfa { self.pdfView.go(to: s) }
        }
    }

    // MARK: Yan panel (içindekiler + notlar)
    private func kurPanel() {
        addChild(panelKontrol)
        let v = panelKontrol.view!
        v.translatesAutoresizingMaskIntoConstraints = false
        v.backgroundColor = .clear
        view.addSubview(v)
        panelKontrol.didMove(toParent: self)
        panelGenislik = v.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: ustCubuk.bottomAnchor),
            v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panelGenislik!,
        ])
        v.clipsToBounds = true
        panel.baslik = part.baslik
        panel.ust = ""
        panel.git = { [weak self] anahtar in self?.sayfayaGit(anahtar) }
        panel.siralanabilir = kendiPart
        panel.adDegistir = { [weak self] k in self?.sayfaAdlandir(k) }
        panel.sil = { [weak self] k in self?.sayfaSilSor(k) }
        panel.tasi = { [weak self] k, h in self?.sayfaTasi(k, oncesine: h) }
        panel.notAc = { [weak self] id in
            guard let self, let n = self.kayit.notlar.first(where: { $0.id == id }) else { return }
            self.sayfayaGit(n.sayfa); self.notuAc(id)
        }
    }
    private func paneliDegistir(_ acik: Bool, animasyon: Bool = true) {
        panelAcik = acik
        panelGenislik?.constant = acik ? 300 : 0
        let sayfa = pdfView.currentPage
        let degistir = { self.view.layoutIfNeeded() }
        if animasyon { UIView.animate(withDuration: 0.25, animations: degistir) { _ in self.olcekleriAyarla(); if let s = sayfa { self.pdfView.go(to: s) } } }
        else { degistir(); olcekleriAyarla() }
    }
    private func paneliGuncelle() {
        guard let doc = pdfView.document else { return }
        var satirlar: [PanelModeli.Satir] = []
        for i in 0..<doc.pageCount {
            guard let p = doc.page(at: i), let a = anahtarlar[ObjectIdentifier(p)] else { continue }
            let b = sayfalar.first(where: { $0.anahtar == a })
            let tur = String(a.prefix(1))
            let ad: String
            if let o = kayit.sayfaAdlari?[a] { ad = o }
            else if kendiPart { ad = "Sayfa \(i + 1)" }
            else { ad = b?.baslik ?? "Not sayfası" }
            let no: Int? = kendiPart ? i + 1 : (tur == "b" ? (b?.bolumSira).map { $0 + 1 } : nil)
            satirlar.append(.init(id: a, baslik: ad, tur: tur, no: no, duzenle: a.hasPrefix("e") || kendiPart))
        }
        panel.satirlar = satirlar
        panel.notlar = kayit.notlar
    }
    /// Uygulamanın kendi gezintisi (kullanıcı düğmesi/atıf/açılış): beklenmedik "ilk sayfaya atlama" tanısından ayırmak için
    private var sonBilerekGitme = Date.distantPast
    private func bilerekGitti() { sonBilerekGitme = Date() }
    private var oncekiSayfaIndeksi = -1
    private func sayfayaGit(_ anahtar: String) {
        bilerekGitti()
        guard let doc = pdfView.document else { return }
        for i in 0..<doc.pageCount { if let p = doc.page(at: i), anahtarlar[ObjectIdentifier(p)] == anahtar { pdfView.go(to: p); return } }
    }
    private func sayfaVarMi(_ anahtar: String) -> Bool {
        guard let doc = pdfView.document else { return false }
        for i in 0..<doc.pageCount { if let p = doc.page(at: i), anahtarlar[ObjectIdentifier(p)] == anahtar { return true } }
        return false
    }
    private var anlikAnahtar: String? { pdfView.currentPage.flatMap { anahtarlar[ObjectIdentifier($0)] } }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // İlk yerleşimde panel KAPALI gelir (Kağan 2026-11-17: "notu her açtığımda yan panel otomatik açılmasın"); yalnız düğmeyle açılır
        if !panelIlkKarar, view.bounds.width > 0 {
            panelIlkKarar = true
            paneliDegistir(false, animasyon: false)
        }
        // Yan yana bölmede genişlik değişir ama viewWillTransition çağrılmaz; sığdırma ölçeğini burada yeniden kur
        let w = pdfView.bounds.width
        if w > 0, abs(w - sonGenislik) > 1 {
            let ilk = sonGenislik == 0
            sonGenislik = w
            if !ilk { genislikDegisti() }
        }
    }
    private var panelIlkKarar = false
    private var sonGenislik: CGFloat = 0
    private var sonSigdir: CGFloat = 0
    private func genislikDegisti() {
        let sigdir = pdfView.scaleFactorForSizeToFit
        guard sigdir > 0 else { return }
        let oran = sonSigdir > 0 ? pdfView.scaleFactor / sonSigdir : 1
        let sayfa = pdfView.currentPage
        pdfView.minScaleFactor = sigdir * 0.5
        pdfView.maxScaleFactor = sigdir * 5
        pdfView.scaleFactor = sigdir * max(oran, 1)
        sonSigdir = sigdir
        if let s = sayfa { pdfView.go(to: s) }
    }

    // MARK: PDF görünümü
    // Kalem çubuğu sol/sağ kenara yerleşince sayfa o şerit kadar içeri çekilir; çubuk metnin üstüne binmez (Kağan 2026-11-17, yan yana kesik harfler).
    // Genişlik değişince viewDidLayoutSubviews → genislikDegisti sığdırmayı yeniden kurar.
    private lazy var pdfSol = pdfView.leadingAnchor.constraint(equalTo: panelKontrol.view.trailingAnchor)
    private lazy var pdfSag = pdfView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
    private static let cubukSeridi: CGFloat = 76   // 16 kenar boşluğu + 56 çubuk + 4
    private func cubukPayiUygula(animasyon: Bool) {
        let k = kalemCubugu.konum
        let sol: CGFloat = k == .sol ? Self.cubukSeridi : 0
        let sag: CGFloat = k == .sag ? -Self.cubukSeridi : 0
        guard pdfSol.constant != sol || pdfSag.constant != sag else { return }
        pdfSol.constant = sol; pdfSag.constant = sag
        if animasyon { UIView.animate(withDuration: 0.28) { self.view.layoutIfNeeded() } } else { view.setNeedsLayout() }
    }

    private func kurPdf() {
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(pdfView, belowSubview: ustCubuk)
        NSLayoutConstraint.activate([
            pdfView.topAnchor.constraint(equalTo: ustCubuk.bottomAnchor),
            pdfSol,
            pdfSag,
            pdfView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = true
        pdfView.pageBreakMargins = UIEdgeInsets(top: 14, left: 24, bottom: 14, right: 24)
        pdfView.autoScales = false
        pdfView.backgroundColor = .clear
        pdfView.pageShadowsEnabled = true
        pdfView.pageOverlayViewProvider = self
        pdfView.isInMarkupMode = true
        let dokun = UITapGestureRecognizer(target: self, action: #selector(pdfDokunuldu(_:)))
        dokun.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]   // yalnız parmak; Pencil çizer
        dokun.cancelsTouchesInView = false
        pdfView.addGestureRecognizer(dokun)
        NotificationCenter.default.addObserver(self, selector: #selector(sayfaDegisti), name: .PDFViewPageChanged, object: pdfView)
        NotificationCenter.default.addObserver(self, selector: #selector(olcekDegisti), name: .PDFViewScaleChanged, object: pdfView)
    }

    // Yakınlaştırma: kalem katmanlarının çözünürlüğü sayfa ölçeğine uyar (pinch bitince, kısa gecikmeyle)
    private var cozunurlukIsi: DispatchWorkItem?
    @objc private func olcekDegisti() {
        cozunurlukIsi?.cancel()
        let is_ = DispatchWorkItem { [weak self] in self?.cozunurluguUygula() }
        cozunurlukIsi = is_
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: is_)
    }
    private func cozunurluguUygula() {
        let f = UIScreen.main.scale * max(pdfView.scaleFactor, 1)
        for k in katmanlar.values { k.cozunurluk(f); k.secim.olcek = max(pdfView.scaleFactor, 0.3); k.yaziOlcegi(max(pdfView.scaleFactor, 0.3)) }
    }

    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> UIView? {
        guard let anahtar = anahtarlar[ObjectIdentifier(page)] else { return nil }
        if let k = katmanlar[anahtar] { return k }
        let k = SayfaKatmani(anahtar: anahtar, sayfaBoyu: page.bounds(for: .mediaBox).size)
        k.tuval.delegate = self
        k.tuval.scrollsToTop = false
        k.tuval.drawingPolicy = (Ayar.ornek || kalemCubugu.parmakla) ? .anyInput : .pencilOnly
        k.tuval.tool = kalemCubugu.pkArac
        k.tuval.isRulerActive = kalemCubugu.cetvel
        k.tuval.drawingGestureRecognizer.isEnabled = kalemCubugu.cizimAktif
        k.secim.etkin = kalemCubugu.arac == .sec
        k.secim.olcek = max(pdfView.scaleFactor, 0.3)
        k.secim.metinHazir = { [weak self, weak k] metin, alan in self?.metinOnayla(k, metin, alan) }
        k.yaziModu(kalemCubugu.arac == .metin)
        k.resimDegisti = { [weak self] m in self?.resimGuncelle(m) }
        k.resimSilindi = { [weak self] id in self?.resimSil(id) }
        k.resimleriGoster((kayit.resimler ?? []).filter { $0.sayfa == anahtar })
        k.resimModu(kalemCubugu.arac == .resim)
        k.yaziEkle = { [weak self, weak k] p in self?.yaziEkle(k, p) }
        k.yaziDegisti = { [weak self] m in self?.yaziGuncelle(m) }
        k.yaziSilindi = { [weak self] id in self?.yaziSil(id) }
        k.yaziKutulariniGoster((kayit.yaziKutulari ?? []).filter { $0.sayfa == anahtar }, olcek: max(pdfView.scaleFactor, 0.3))
        k.cizimDegisti = { [weak self, weak k] in guard let self, let k else { return }; self.cizimiAl(k); self.kirli = true; self.taslakPlanla() }
        if let d = kayit.cizimler[anahtar], let cizim = try? PKDrawing(data: d) { k.tuval.drawing = cizim }
        k.notAc = { [weak self] id in self?.notuAc(id) }
        k.notTasindi = { [weak self] id, nokta in self?.notTasi(id, nokta) }
        k.notPencereyeBirakildi = { [weak self] id, nokta, w in self?.notPencereyeBirak(id, nokta, w) }
        k.notlarYenile = { [weak self] in self?.notlariTazele() }
        k.baskaSayfayaBirak = { [weak self, weak k] cizgiler, nokta in
            guard let self, let k else { return false }
            let pn = self.pdfView.convert(nokta, from: k)
            guard let sayfa = self.pdfView.page(for: pn, nearest: false), let anahtar = self.anahtarlar[ObjectIdentifier(sayfa)], anahtar != k.anahtar, let hedef = self.katmanlar[anahtar] else { return false }
            let m = self.pdfView.convert(pn, to: sayfa), boy = sayfa.bounds(for: .mediaBox)
            hedef.secim.yapistir(merkez: CGPoint(x: m.x, y: boy.height - m.y), cizgiler: cizgiler)
            return true
        }
        k.notSil = { [weak self] id in self?.notSil(id) }
        k.notlariGoster(kayit.notlar.filter { $0.sayfa == anahtar }, gizli: notlarGizli)
        katmanlar[anahtar] = k
        k.cozunurluk(UIScreen.main.scale * max(pdfView.scaleFactor, 1))
        let isaretli = durum == "yarim" ? Konum.kaldim(part.id) : nil
        k.ayrac(anahtar == isaretli)
        return k
    }

    func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: UIView, for page: PDFPage) {
        guard let k = overlayView as? SayfaKatmani else { return }
        cizimiAl(k)
        katmanlar[k.anahtar] = nil
    }

    private func cizimiAl(_ k: SayfaKatmani) {
        let veri = k.tuval.drawing.strokes.isEmpty ? nil : k.tuval.drawing.dataRepresentation()
        if kayit.cizimler[k.anahtar] != veri { kayit.cizimler[k.anahtar] = veri }
    }

    // MARK: Çizim olayları
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard let k = canvasView.superview as? SayfaKatmani, !k.secimSuruyor else { return }
        // Kayıtlı çizim sayfaya yüklenirken de bu olay gelir; içerik kayıttakiyle aynıysa "değişti" sayma
        let eski = kayit.cizimler[k.anahtar].flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
        if canvasView.drawing.dataRepresentation() == eski.dataRepresentation() { return }
        cizimiAl(k)
        kirli = true
        taslakPlanla()
    }
    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) { kalemCubugu.ayariKapat() }
    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        if ciftDokunusSilgisi, kalemCubugu.arac == .silgi {
            ciftDokunusSilgisi = false
            kalemCubugu.sec(oncekiArac)
        }
    }

    // MARK: Kendi kalem çubuğu
    private func kurKalemCubugu() {
        kalemCubugu.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(kalemCubugu)
        // Çubuk okuyucu alanının tamamını kaplar ve kendi içinde konumlanır (taşınabilir); boş yerlerden dokunuşlar PDF'e geçer
        NSLayoutConstraint.activate([
            kalemCubugu.topAnchor.constraint(equalTo: pdfView.topAnchor),
            kalemCubugu.bottomAnchor.constraint(equalTo: pdfView.bottomAnchor),
            // PDF'in kendisine değil okuma alanının tamamına bağlı: PDF çubuk şeridi kadar daralınca çubuk yerinde kalır
            kalemCubugu.leadingAnchor.constraint(equalTo: panelKontrol.view.trailingAnchor),
            kalemCubugu.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        cubukPayiUygula(animasyon: false)
        kalemCubugu.konumDegisti = { [weak self] in self?.cubukPayiUygula(animasyon: true) }
        kalemCubugu.aracDegisti = { [weak self] in self?.aracUygula() }
        kalemCubugu.resimEkle = { [weak self] kaynak in self?.resimEkleSor(kaynak) }
        kalemCubugu.geriAl = { [weak self] in self?.kendiGeriAlma.undo() }
        kalemCubugu.yinele = { [weak self] in self?.kendiGeriAlma.redo() }
        kalemCubugu.cetvelDegisti = { [weak self] acik in self?.katmanlar.values.forEach { $0.tuval.isRulerActive = acik } }
        kalemCubugu.parmakDegisti = { [weak self] acik in self?.katmanlar.values.forEach { $0.tuval.drawingPolicy = acik ? .anyInput : .pencilOnly } }
        kalemCubugu.yapistirilabilir = { !SecimPanosu.kopya.isEmpty }
        kalemCubugu.yapistir = { [weak self] in self?.kopyayiYapistir() }
        kalemCubugu.isHidden = !paletAcik
    }
    private func aracUygula() {
        for k in katmanlar.values {
            k.tuval.tool = kalemCubugu.pkArac
            k.tuval.drawingGestureRecognizer.isEnabled = kalemCubugu.cizimAktif
            k.secim.etkin = kalemCubugu.arac == .sec
            k.yaziModu(kalemCubugu.arac == .metin)
            k.resimModu(kalemCubugu.arac == .resim)
        }
        // Gezin aracı: Apple Pencil ile de sayfa kaydırılır/sürüklenir (normalde yalnız parmak kaydırır)
        let tipler: [NSNumber] = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue)
        pdfKaydirma?.panGestureRecognizer.allowedTouchTypes = kalemCubugu.arac == .gezin ? tipler + [pencil] : tipler
    }
    private var pdfKaydirma: UIScrollView? {
        func bul(_ v: UIView) -> UIScrollView? {
            if let s = v as? UIScrollView, !(s is PKCanvasView) { return s }
            for a in v.subviews { if let s = bul(a) { return s } }
            return nil
        }
        return bul(pdfView)
    }

    // MARK: Yazı kutuları ve metne çevirme
    private func yaziEkle(_ k: SayfaKatmani?, _ p: CGPoint) {
        guard let k else { return }
        var m = YaziKutusu(sayfa: k.anahtar, x: Double(p.x), y: Double(p.y))
        m.genislik = Double(min(300, max(k.bounds.width - p.x - 20, 120)))
        var liste = kayit.yaziKutulari ?? []; liste.append(m); kayit.yaziKutulari = liste
        kirli = true; taslakPlanla()
        k.yaziKutulariniGoster(liste.filter { $0.sayfa == k.anahtar }, olcek: max(pdfView.scaleFactor, 0.3))
        k.yaziOdakla(m.id)
    }
    private func yaziGuncelle(_ m: YaziKutusu) {
        guard var liste = kayit.yaziKutulari, let i = liste.firstIndex(where: { $0.id == m.id }) else { return }
        if liste[i] != m { liste[i] = m; kayit.yaziKutulari = liste; kirli = true; taslakPlanla() }
    }
    private func yaziSil(_ id: String) {
        kayit.yaziKutulari?.removeAll { $0.id == id }
        kirli = true; taslakPlanla()
    }
    /// Seçilen el yazısı tanındı: düzeltilebilir metin gösterilir, onaylanırsa yazı kutusuna dönüşür ve el yazısı silinir
    private func metinOnayla(_ k: SayfaKatmani?, _ metin: String, _ r: CGRect) {
        guard let k else { return }
        guard !metin.isEmpty else { bilgiGoster("Metin tanınamadı"); return }
        let a = UIAlertController(title: "Metne çevrildi", message: "Gerekirse düzelt. Eklenince seçili el yazısı silinir.", preferredStyle: .alert)
        a.addTextField { $0.text = metin; $0.accessibilityIdentifier = "metin-duzelt" }
        a.addAction(UIAlertAction(title: "Ekle", style: .default) { [weak self, weak k, weak a] _ in
            guard let self, let k else { return }
            var m = YaziKutusu(sayfa: k.anahtar, x: Double(r.minX), y: Double(max(r.minY - 16, 0)))
            m.genislik = Double(min(max(r.width + 60, 180), max(k.bounds.width - r.minX - 10, 120)))
            m.metin = a?.textFields?.first?.text ?? metin
            var liste = self.kayit.yaziKutulari ?? []; liste.append(m); self.kayit.yaziKutulari = liste
            k.secim.secimiSil()
            k.yaziKutulariniGoster(liste.filter { $0.sayfa == k.anahtar }, olcek: max(self.pdfView.scaleFactor, 0.3))
            self.kirli = true; self.taslakPlanla()
        })
        a.addAction(UIAlertAction(title: "Vazgeç", style: .cancel))
        present(a, animated: true)
    }
    private func kopyayiYapistir() {
        guard let p = pdfView.currentPage, let a = anahtarlar[ObjectIdentifier(p)], let k = katmanlar[a] else { return }
        kalemCubugu.sec(.sec)
        let m = pdfView.convert(CGPoint(x: pdfView.bounds.midX, y: pdfView.bounds.midY), to: p)
        let boy = p.bounds(for: .mediaBox)
        k.secim.yapistir(merkez: CGPoint(x: m.x, y: boy.height - m.y))   // PDF koordinatı (alt-sol) → katman (üst-sol)
    }

    // MARK: Apple Pencil çift dokunuş / Pro sıkıştırma
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) { kalemDokunusu() }
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) { kalemDokunusu() }
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { kalemDokunusu() }
    }
    private func kalemDokunusu() {
        if kalemCubugu.arac == .silgi { ciftDokunusSilgisi = false; kalemCubugu.sec(oncekiArac) }
        else { oncekiArac = kalemCubugu.arac; ciftDokunusSilgisi = true; kalemCubugu.sec(.silgi) }
        bilgiGoster(kalemCubugu.arac == .silgi ? "Silgi" : "Kalem")
    }

    // MARK: İlerleme
    @objc private func sayfaDegisti() {
        guard konumHazir else { return }   // belge yüklenirken gelen ilk-sayfa bildirimi kayıtlı konumu ezmesin
        guard let p = pdfView.currentPage, let anahtar = anahtarlar[ObjectIdentifier(p)] else { return }
        let indeks = pdfView.document?.index(for: p) ?? -1
        if indeks == 0, oncekiSayfaIndeksi >= 2, Date().timeIntervalSince(sonBilerekGitme) > 1.5 {
            Tani.yaz("beklenmedik ilk sayfaya atlama", "\(part.id) önceki=\(oncekiSayfaIndeksi) araç=\(kalemCubugu.arac.rawValue)")
        }
        oncekiSayfaIndeksi = indeks
        panel.secili = anahtar
        Konum.sonYaz(part.id, anahtar)      // part'tan çıkınca tekrar girince bu sayfaya dönülür
        kaldimDugmesiniGuncelle()
        guard let b = sayfalar.first(where: { $0.anahtar == anahtar }), let sira = b.bolumSira else { return }
        // Yalnız konum tutulur; "kalınan yer" ve "bitti" yalnız kullanıcı işaretleyince değişir
        IcerikYonetici.ortak.ilerlemeYaz(part.id) { i in
            i.sayfa = sira
            var z = Set(i.ziyaret ?? []); z.insert(sira); i.ziyaret = Array(z).sorted()
        }
        sonSayfadami = sira >= part.bolumler.count - 1
        bitirDugmesiniGuncelle()
    }

    // MARK: Kalınan yer ve bitti işareti (yalnız elle)
    private var sonSayfadami = false
    private var kendiPart: Bool { part.id.hasPrefix("k-") }
    private let bitirDugmesi = UIButton(type: .system)
    private var durum: String? { IcerikYonetici.ortak.ilerleme[part.id]?.durum }

    /// "Burada kaldım": işaret şu anki sayfaya konur. İşaret zaten bu sayfadaysa kaldırılır; başka sayfadaysa buraya taşınır.
    private func kaldimDegistir() {
        guard let a = anlikAnahtar else { return }
        let burada = durum == "yarim" && Konum.kaldim(part.id) == a
        if burada {
            Konum.kaldimYaz(part.id, nil)
            IcerikYonetici.ortak.ilerlemeYaz(part.id) { i in i.durum = nil }
            bilgiGoster("Kalınan yer kaldırıldı")
        } else {
            Konum.kaldimYaz(part.id, a)
            IcerikYonetici.ortak.ilerlemeYaz(part.id) { i in i.durum = "yarim" }
            bilgiGoster("Kalınan yer işaretlendi")
        }
        kaldimDugmesiniGuncelle()
    }
    private func bitirDegistir() {
        let bitti = durum == "bitti"
        if !bitti { Konum.kaldimYaz(part.id, nil) }
        IcerikYonetici.ortak.ilerlemeYaz(part.id) { i in i.durum = bitti ? nil : "bitti" }
        bilgiGoster(bitti ? "Bitti işareti kaldırıldı" : "Part bitti olarak işaretlendi")
        bitirDugmesiniGuncelle(); kaldimDugmesiniGuncelle()
    }
    private func kaldimDugmesiniGuncelle() {
        let isaretli = durum == "yarim" ? Konum.kaldim(part.id) : nil
        let burada = isaretli != nil && isaretli == anlikAnahtar
        kaldimDugmesi.setImage(UIImage(systemName: burada ? "bookmark.fill" : "bookmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)), for: .normal)
        kaldimDugmesi.toolTip = burada ? "Kalınan yeri kaldır" : (isaretli != nil ? "Kalınan yeri buraya taşı" : "Burada kaldım")
        for (anahtar, k) in katmanlar { k.ayrac(anahtar == isaretli) }   // işaretli sayfanın köşesinde ayraç şeridi
    }
    private func kurBitirDugmesi() {
        var c = UIButton.Configuration.filled()
        c.cornerStyle = .capsule
        c.baseBackgroundColor = Tema.dolguUI; c.baseForegroundColor = Tema.dolguUstuUI
        c.contentInsets = NSDirectionalEdgeInsets(top: 13, leading: 24, bottom: 13, trailing: 24)
        bitirDugmesi.configuration = c
        bitirDugmesi.translatesAutoresizingMaskIntoConstraints = false
        bitirDugmesi.alpha = 0; bitirDugmesi.isHidden = true
        bitirDugmesi.accessibilityIdentifier = "bitiriDugmesi"
        bitirDugmesi.addAction(UIAction { [weak self] _ in self?.bitirDegistir() }, for: .touchUpInside)
        view.addSubview(bitirDugmesi)
        NSLayoutConstraint.activate([
            bitirDugmesi.centerXAnchor.constraint(equalTo: pdfView.centerXAnchor),
            bitirDugmesi.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -88),
        ])
    }
    private func bitirDugmesiniGuncelle() {
        guard var c = bitirDugmesi.configuration else { return }
        let bitti = durum == "bitti"
        c.attributedTitle = AttributedString(bitti ? "Bitti · işareti kaldır" : "Bitti olarak işaretle", attributes: AttributeContainer([.font: Tema.uiArayuz(15, 700)]))
        bitirDugmesi.configuration = c
        let goster = sonSayfadami && !kendiPart
        if goster { bitirDugmesi.isHidden = false }
        UIView.animate(withDuration: 0.25, animations: { self.bitirDugmesi.alpha = goster ? 1 : 0 }) { _ in if !goster { self.bitirDugmesi.isHidden = true } }
    }

    // MARK: Şekil / tablo atıfları
    @objc private func pdfDokunuldu(_ g: UITapGestureRecognizer) {
        kalemCubugu.ayariKapat()
        let n = g.location(in: pdfView)
        guard let sayfa = pdfView.page(for: n, nearest: false), let anahtar = anahtarlar[ObjectIdentifier(sayfa)],
              let atiflar = sayfalar.first(where: { $0.anahtar == anahtar })?.atiflar else { return }
        let p = pdfView.convert(n, to: sayfa)
        let y = Double(sayfa.bounds(for: .mediaBox).height - p.y)
        guard let a = atiflar.first(where: { p.x >= $0.x - 8 && p.x <= $0.x + $0.w + 8 && y >= $0.y - 8 && y <= $0.y + $0.h + 8 }) else { return }
        if !hedefeGit(a.ad) {
            guard let id = AtifIndeksi.partBul(a.ad), id != part.id else { bilgiGoster("\(a.ad) bulunamadı"); return }
            kirliyseSor { [weak self] in self?.atla?(id, a.ad) }
        }
    }
    /// Bu part'ta varsa şekle/tabloya kaydırır.
    private func hedefeGit(_ ad: String) -> Bool {
        bilerekGitti()
        guard let doc = pdfView.document else { return false }
        let adaylar = [ad, AtifIndeksi.temel(ad)]
        for (i, b) in sayfalar.enumerated() {
            guard let hedefler = b.hedefler, let anahtar = adaylar.first(where: { hedefler[$0] != nil }), let y = hedefler[anahtar],
                  let s = doc.page(at: i) else { continue }
            let yukseklik = s.bounds(for: .mediaBox).height
            pdfView.go(to: PDFDestination(page: s, at: CGPoint(x: 0, y: yukseklik - CGFloat(y) + 24)))
            return true
        }
        return false
    }

    // MARK: Kayıt
    /// Otomatik kayıt (Kağan 2026-11-07): değişiklikten ~1,5 sn sonra kendiliğinden gerçek kayda yazılır; çıkarken soru sorulmaz.
    private func taslakPlanla() {
        panel.notlar = kayit.notlar
        taslakIsi?.cancel()
        let is_ = DispatchWorkItem { [weak self] in self?.kaydet(sessiz: true) }
        taslakIsi = is_
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: is_)
    }
    private func kaydet(sessiz: Bool = false) {
        for k in katmanlar.values { cizimiAl(k) }
        kayit.zaman = Zaman.simdi
        taslakIsi?.cancel()
        if !Ayar.ornek {
            if Depo.yaz(kayit, Depo.kayitURL(part.id)) { try? FileManager.default.removeItem(at: Depo.taslakURL(part.id)) }
            Senkron.ortak.partKaydedildi(part.id)
            Yedek.ortak.planla()
        }
        kirli = false
        if !sessiz { bilgiGoster("Kaydedildi") }
    }
    private func vazgec() {
        taslakIsi?.cancel()
        try? FileManager.default.removeItem(at: Depo.taslakURL(part.id))
        kirli = false
    }
    private func kirliyseKaydet() { if kirli { kaydet(sessiz: true) } }
    private func cik() { kirliyseSor { [weak self] in self?.kapat?() } }
    /// Kaydedilmemiş değişiklik varsa sorar; sonra `devam` çalışır (Pencil/palet temizliği dahil).
    private func kirliyseSor(_ devam: @escaping () -> Void) {
        if kirli { kaydet(sessiz: true) }   // soru yok: değişiklikler çıkarken de kaydedilir
        temizle(); devam()
    }
    private func temizle() {
        Senkron.ortak.acikPartlar.remove(part.id)
    }

    // MARK: Ek sayfalar
    private func ekSayfaYerlestir(_ ek: EkSayfa, belge: PDFDocument) {
        var hedef = belge.pageCount
        for i in 0..<belge.pageCount { if let p = belge.page(at: i), anahtarlar[ObjectIdentifier(p)] == ek.sonra { hedef = i + 1; break } }
        let s = BosSayfa(desen: BosSayfa.Desen(rawValue: ek.desen ?? "") ?? (ek.cizgili ? .cizgili : .duz))
        anahtarlar[ObjectIdentifier(s)] = "e" + ek.id
        belge.insert(s, at: hedef)
    }
    private func sayfaEkle(_ desen: BosSayfa.Desen) {
        guard let doc = pdfView.document, let p = pdfView.currentPage, let anahtar = anahtarlar[ObjectIdentifier(p)] else { return }
        var ek = EkSayfa(sonra: anahtar)
        ek.cizgili = desen != .duz
        ek.desen = desen.rawValue
        let s = BosSayfa(desen: desen)
        anahtarlar[ObjectIdentifier(s)] = "e" + ek.id
        doc.insert(s, at: doc.index(for: p) + 1)
        kayit.ekSayfalar.append(ek)
        sirayiKaydet()
        kirli = true; taslakPlanla(); paneliGuncelle()
        pdfView.go(to: s)
    }
    /// Üst menüdeki "Bu sayfayı sil": şu an görünen sayfa
    private func sayfaSil() {
        if let a = anlikAnahtar { sayfaSilSor(a) }
    }
    private func sayfaIndeksi(_ anahtar: String) -> Int? {
        guard let doc = pdfView.document else { return nil }
        for i in 0..<doc.pageCount { if let p = doc.page(at: i), anahtarlar[ObjectIdentifier(p)] == anahtar { return i } }
        return nil
    }
    private func silinebilirMi(_ k: String) -> Bool { k.hasPrefix("e") || kendiPart }

    /// Kendi not/PDF'lerde sayfaların tam sırası kayıtta tutulur (eklenen, silinen, taşınan sayfalar dahil)
    private func sirayiKaydet() {
        guard kendiPart, let doc = pdfView.document else { return }
        var yeni: [String] = []
        for i in 0..<doc.pageCount { if let p = doc.page(at: i), let a = anahtarlar[ObjectIdentifier(p)] { yeni.append(a) } }
        kayit.sira = yeni
    }
    /// Açılışta: silinen içerik sayfalarını çıkar, kayıtlı sıraya diz
    private func sayfaDuzeniniUygula(_ doc: PDFDocument) {
        for a in kayit.silinen ?? [] {
            for i in 0..<doc.pageCount { if let p = doc.page(at: i), anahtarlar[ObjectIdentifier(p)] == a { doc.removePage(at: i); break } }
        }
        guard let sira = kayit.sira else { return }
        var mevcut: [String: PDFPage] = [:]
        for i in 0..<doc.pageCount { if let p = doc.page(at: i), let a = anahtarlar[ObjectIdentifier(p)] { mevcut[a] = p } }
        var yeni: [PDFPage] = sira.compactMap { mevcut[$0] }
        let kullanilan = Set(sira)
        for i in 0..<doc.pageCount { if let p = doc.page(at: i), let a = anahtarlar[ObjectIdentifier(p)], !kullanilan.contains(a) { yeni.append(p) } }
        guard yeni.count == doc.pageCount else { return }
        for i in (0..<doc.pageCount).reversed() { doc.removePage(at: i) }
        for (i, p) in yeni.enumerated() { doc.insert(p, at: i) }
    }

    /// Sol panelden sürükleyerek sıralama: k sayfası, hedef sayfasının yerine girer (aşağı çekilince altına, yukarı çekilince üstüne)
    private func sayfaTasi(_ k: String, oncesine hedef: String) {
        guard kendiPart, k != hedef, let doc = pdfView.document, let a = sayfaIndeksi(k), let b = sayfaIndeksi(hedef), let p = doc.page(at: a) else { return }
        let gorunen = pdfView.currentPage
        doc.removePage(at: a)
        let h = sayfaIndeksi(hedef) ?? doc.pageCount
        doc.insert(p, at: min(a < b ? h + 1 : h, doc.pageCount))
        sirayiKaydet()
        kirli = true; taslakPlanla(); paneliGuncelle()
        if let g = gorunen { pdfView.go(to: g) }
    }

    private func sayfaAdlandir(_ k: String) {
        let su = panel.satirlar.first { $0.id == k }?.baslik ?? ""
        let a = UIAlertController(title: "Sayfa adı", message: "Boş bırakırsan varsayılan ad kullanılır.", preferredStyle: .alert)
        a.addTextField { $0.text = su; $0.clearButtonMode = .whileEditing; $0.autocapitalizationType = .sentences; $0.accessibilityIdentifier = "sayfa-adi" }
        a.addAction(UIAlertAction(title: "Tamam", style: .default) { [weak self, weak a] _ in
            guard let self else { return }
            let t = (a?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var m = self.kayit.sayfaAdlari ?? [:]
            m[k] = t.isEmpty ? nil : t
            self.kayit.sayfaAdlari = m.isEmpty ? nil : m
            self.kirli = true; self.taslakPlanla(); self.paneliGuncelle()
        })
        a.addAction(UIAlertAction(title: "Vazgeç", style: .cancel))
        present(a, animated: true)
    }

    private func sayfaSilSor(_ k: String) {
        guard silinebilirMi(k) else { bilgiGoster("Bu sayfa silinemez"); return }
        guard (pdfView.document?.pageCount ?? 0) > 1 else { bilgiGoster("Son sayfa silinemez"); return }
        let ad = panel.satirlar.first { $0.id == k }?.baslik ?? "Sayfa"
        let a = UIAlertController(title: "“\(ad)” silinsin mi?", message: "Sayfadaki çizimler, yazılar ve notlar da silinir.", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Sil", style: .destructive) { [weak self] _ in self?.sayfaSilUygula(k) })
        a.addAction(UIAlertAction(title: "Vazgeç", style: .cancel))
        present(a, animated: true)
    }
    private func sayfaSilUygula(_ anahtar: String) {
        guard let doc = pdfView.document, let i = sayfaIndeksi(anahtar), doc.pageCount > 1 else { return }
        if anahtar.hasPrefix("e") {
            let id = String(anahtar.dropFirst())
            let onceki = kayit.ekSayfalar.first(where: { $0.id == id })?.sonra ?? ""
            for j in kayit.ekSayfalar.indices where kayit.ekSayfalar[j].sonra == anahtar { kayit.ekSayfalar[j].sonra = onceki }
            kayit.ekSayfalar.removeAll { $0.id == id }
        } else {
            kayit.silinen = (kayit.silinen ?? []) + [anahtar]
        }
        kayit.cizimler[anahtar] = nil
        kayit.notlar.removeAll { $0.sayfa == anahtar }
        kayit.yaziKutulari?.removeAll { $0.sayfa == anahtar }
        kayit.resimler?.removeAll { $0.sayfa == anahtar }
        kayit.sayfaAdlari?[anahtar] = nil
        katmanlar[anahtar] = nil
        doc.removePage(at: i)
        sirayiKaydet()
        kirli = true; taslakPlanla(); paneliGuncelle()
    }


    // MARK: Paylaş (çizimler sayfalara işlenmiş PDF)
    private func paylas(_ kaynak: UIView) {
        guard let doc = pdfView.document else { return }
        for k in katmanlar.values { cizimiAl(k) }
        guard let url = PdfPaylas.uret(belge: doc, cizimler: kayit.cizimler, anahtar: { [weak self] p in self?.anahtarlar[ObjectIdentifier(p)] }, ad: part.baslik, yazilar: kayit.yaziKutulari ?? [], resimler: kayit.resimler ?? []) else {
            bilgiGoster("PDF hazırlanamadı"); return
        }
        let a = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        a.popoverPresentationController?.sourceView = kaynak
        a.popoverPresentationController?.sourceRect = kaynak.bounds
        present(a, animated: true)
    }

    // MARK: Görseller
    private func galeriAc() {
        var c = PHPickerConfiguration()
        c.filter = .images; c.selectionLimit = 1
        let p = PHPickerViewController(configuration: c)
        p.delegate = self
        enUstteSun(p, ad: "galeri")
    }
    /// Çubuktaki Görsel düğmesi: yeni görsel ekletir (var olanları taşımak/boyutlandırmak araç açıkken zaten çalışır)
    private func resimEkleSor(_ kaynak: UIView) {
        let a = UIAlertController(title: "Görsel ekle", message: nil, preferredStyle: .actionSheet)
        a.addAction(UIAlertAction(title: "Galeriden seç", style: .default) { [weak self] _ in self?.galeriAc() })
        a.addAction(UIAlertAction(title: "Fotoğraf çek", style: .default) { [weak self] _ in self?.kameraAc() })
        a.addAction(UIAlertAction(title: "Vazgeç (mevcut görselleri düzenle)", style: .cancel))
        a.popoverPresentationController?.sourceView = kaynak
        a.popoverPresentationController?.sourceRect = kaynak.bounds
        enUstteSun(a, ad: "görsel menüsü")
    }
    private func kameraAc() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { bilgiGoster("Kamera kullanılamıyor"); return }
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = self
        enUstteSun(p, ad: "kamera")
    }
    /// Açık bir ekran (panel, uyarı, menü kapanışı) varsa onun üstünden açar; açılmazsa tanı günlüğüne yazar
    private func enUstteSun(_ vc: UIViewController, ad: String) {
        var ust: UIViewController = self
        while let s = ust.presentedViewController { ust = s }
        if ust !== self { Tani.yaz("\(ad) açılırken üstte ekran vardı", String(describing: type(of: ust))) }
        ust.present(vc, animated: true) { [weak vc] in
            if vc?.presentingViewController == nil { Tani.yaz("\(ad) gösterilmedi") }
        }
    }
    /// Seçilen/çekilen görseli şu an görünen sayfanın ortasına koyar ve Görsel aracını açar
    private func resmiYerlestir(_ img: UIImage) {
        guard let p = pdfView.currentPage, let anahtar = anahtarlar[ObjectIdentifier(p)], let k = ResimDepo.kaydet(img) else { Tani.yaz("görsel yerleştirilemedi", "sayfa/anahtar/kayıt"); bilgiGoster("Görsel eklenemedi"); return }
        let boy = p.bounds(for: .mediaBox)
        let merkez = pdfView.convert(CGPoint(x: pdfView.bounds.midX, y: pdfView.bounds.midY), to: p)
        let oran = k.boyut.height / max(k.boyut.width, 1)
        var w = min(boy.width * 0.6, 420)
        if w * oran > boy.height * 0.7 { w = boy.height * 0.7 / oran }
        let h = w * oran
        let x = min(max(merkez.x - w / 2, 10), max(boy.width - w - 10, 10))
        let y = min(max(boy.height - merkez.y - h / 2, 10), max(boy.height - h - 10, 10))
        let m = ResimKutusu(sayfa: anahtar, x: Double(x), y: Double(y), genislik: Double(w), yukseklik: Double(h), dosya: k.dosya)
        var liste = kayit.resimler ?? []; liste.append(m); kayit.resimler = liste
        kirli = true; taslakPlanla()
        kalemCubugu.sec(.resim)
        katmanlar[anahtar]?.resimleriGoster(liste.filter { $0.sayfa == anahtar })
        katmanlar[anahtar]?.resimSec(m.id)
        bilgiGoster("Görsel eklendi · sürükle, köşesinden boyutlandır")
    }
    private func resimGuncelle(_ m: ResimKutusu) {
        guard var liste = kayit.resimler, let i = liste.firstIndex(where: { $0.id == m.id }) else { return }
        if liste[i] != m { liste[i] = m; kayit.resimler = liste; kirli = true; taslakPlanla() }
    }
    private func resimSil(_ id: String) {
        kayit.resimler?.removeAll { $0.id == id }
        kirli = true; taslakPlanla()
    }

    // MARK: Yapışkan notlar

    private func notEkle() {
        guard let p = pdfView.currentPage, let anahtar = anahtarlar[ObjectIdentifier(p)] else { return }
        let merkez = CGPoint(x: pdfView.bounds.midX, y: pdfView.bounds.midY)
        let pdfNokta = pdfView.convert(merkez, to: p)
        let boy = p.bounds(for: .mediaBox)
        let x = min(max(pdfNokta.x, 30), boy.width - 30), y = min(max(boy.height - pdfNokta.y, 30), boy.height - 30)
        let not = YapiskanNot(sayfa: anahtar, x: Double(x), y: Double(y))
        kayit.notlar.append(not)
        kirli = true; taslakPlanla()
        katmanlar[anahtar]?.notlariGoster(kayit.notlar.filter { $0.sayfa == anahtar }, gizli: false)
        notlarGizli = false
        notuAc(not.id)
    }
    private func notuAc(_ id: String) {
        guard let not = kayit.notlar.first(where: { $0.id == id }) else { return }
        let ed = NotEditoru(not: not)
        ed.bitti = { [weak self] yeni in
            guard let self, let i = self.kayit.notlar.firstIndex(where: { $0.id == id }) else { return }
            if self.kayit.notlar[i] != yeni { self.kayit.notlar[i] = yeni; self.kirli = true; self.taslakPlanla() }
            self.katmanlar[yeni.sayfa]?.notlariGoster(self.kayit.notlar.filter { $0.sayfa == yeni.sayfa }, gizli: self.notlarGizli)
            self.paletiGoster(self.paletAcik)
        }
        ed.sil = { [weak self] in self?.notSil(id) }
        ed.modalPresentationStyle = .formSheet
        ed.preferredContentSize = NotEditoru.varsayilanBoy(view.window?.bounds.size ?? view.bounds.size)
        present(ed, animated: true)
    }
    private func notTasi(_ id: String, _ nokta: CGPoint) {
        guard let i = kayit.notlar.firstIndex(where: { $0.id == id }) else { return }
        kayit.notlar[i].x = Double(nokta.x); kayit.notlar[i].y = Double(nokta.y)
        kirli = true; taslakPlanla()
    }
    private func notlariTazele() {
        for (anahtar, k) in katmanlar { k.notlariGoster(kayit.notlar.filter { $0.sayfa == anahtar }, gizli: notlarGizli) }
    }
    /// Not başka bir sayfanın üstüne bırakılınca o sayfaya taşınır (aynı sayfadaysa yalnız yeri değişir).
    private func notPencereyeBirak(_ id: String, _ nokta: CGPoint, _ pencere: UIWindow) {
        guard let i = kayit.notlar.firstIndex(where: { $0.id == id }) else { return }
        let pn = pdfView.convert(nokta, from: pencere)
        if let sayfa = pdfView.page(for: pn, nearest: true), let anahtar = anahtarlar[ObjectIdentifier(sayfa)] {
            let pdfNokta = pdfView.convert(pn, to: sayfa), boy = sayfa.bounds(for: .mediaBox)
            kayit.notlar[i].sayfa = anahtar
            kayit.notlar[i].x = Double(min(max(pdfNokta.x, 28), boy.width - 28))
            kayit.notlar[i].y = Double(min(max(boy.height - pdfNokta.y, 28), boy.height - 28))
            kirli = true; taslakPlanla()
        }
        notlariTazele()
    }
    private func notSil(_ id: String) {
        guard let not = kayit.notlar.first(where: { $0.id == id }) else { return }
        kayit.notlar.removeAll { $0.id == id }
        kirli = true; taslakPlanla()
        katmanlar[not.sayfa]?.notlariGoster(kayit.notlar.filter { $0.sayfa == not.sayfa }, gizli: notlarGizli)
    }
    private func notlariDegistir() {
        notlarGizli.toggle()
        for (anahtar, k) in katmanlar { k.notlariGoster(kayit.notlar.filter { $0.sayfa == anahtar }, gizli: notlarGizli) }
        bilgiGoster(notlarGizli ? "Notlar gizlendi" : "Notlar gösteriliyor")
    }

    // MARK: Araç paleti
    private func paletiGoster(_ acik: Bool) {
        paletAcik = acik
        kalemCubugu.isHidden = !acik
    }

    // MARK: Üst çubuk
    private func kurUstCubuk() {
        ustCubuk.translatesAutoresizingMaskIntoConstraints = false
        ustCubuk.backgroundColor = .clear
        view.addSubview(ustCubuk)
        let cizgi = UIView(); cizgi.backgroundColor = .clear; cizgi.translatesAutoresizingMaskIntoConstraints = false
        ustCubuk.addSubview(cizgi)

        let geri = ustDugme(ikinciBolme ? "Kapat" : "Geri", sembol: ikinciBolme ? "xmark" : "chevron.left") { [weak self] in self?.cik() }
        geri.accessibilityIdentifier = ikinciBolme ? "bolmeKapat" : "geri"
        geri.toolTip = ikinciBolme ? "Bu bölmeyi kapat" : "Kütüphaneye dön"
        baslikEtiket.text = part.id.hasPrefix("k-") ? part.baslik : "Part \(part.no) · \(part.baslik)"
        baslikEtiket.font = Tema.uiBaslik(17, 600)
        baslikEtiket.textColor = Tema.murekkepUI
        baslikEtiket.lineBreakMode = .byTruncatingTail
        baslikEtiket.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        view.tintColor = Tema.murekkepUI
        let panelDugme = ikonDugme("sidebar.left", ad: "Bölümler ve notlar") { [weak self] in guard let self else { return }; self.paneliDegistir(!self.panelAcik) }
        panelDugme.accessibilityIdentifier = "icindekiler"
        let kalem = ikonDugme("pencil.tip.crop.circle", ad: "Kalem araçları") { [weak self] in guard let self else { return }; self.paletiGoster(!self.paletAcik) }
        let not = ikonDugme("note.text.badge.plus", ad: "Yapışkan not ekle") { [weak self] in self?.notEkle() }
        not.accessibilityIdentifier = "notEkle"

        let sayfaMenu = UIButton(type: .system)
        sayfaMenu.setImage(UIImage(systemName: "doc.badge.plus"), for: .normal)
        sayfaMenu.showsMenuAsPrimaryAction = true
        sayfaMenu.accessibilityIdentifier = "sayfaMenu"
        sayfaMenu.toolTip = "Sayfa ekle ve düzenle"
        kaydetDugmesi.toolTip = "Çizimleri ve notları kaydet"
        sayfaMenu.accessibilityLabel = "Sayfa ekle ve düzenle"
        sayfaMenu.widthAnchor.constraint(equalToConstant: 42).isActive = true
        sayfaMenu.heightAnchor.constraint(equalToConstant: 42).isActive = true
        // Kağan 2026-11-17: menünün en üstünde şu an açık sayfanın türü (aynısından bir tane daha eklemek tek dokunuş)
        let turler = UIDeferredMenuElement.uncached { [weak self] tamam in
            let tum: [(BosSayfa.Desen, String, String)] = [
                (.cizgili, "Çizgili sayfa ekle", "line.3.horizontal"), (.kareli, "Kareli sayfa ekle", "squareshape.split.3x3"),
                (.noktali, "Noktalı sayfa ekle", "circle.grid.3x3"), (.duz, "Düz sayfa ekle", "doc"),
            ]
            let su = (self?.pdfView.currentPage as? BosSayfa)?.desen
            let sirali = tum.filter { $0.0 == su } + tum.filter { $0.0 != su }
            var ogeler: [UIMenuElement] = sirali.map { t in
                UIAction(title: t.1, image: UIImage(systemName: t.2)) { [weak self] _ in self?.sayfaEkle(t.0) }
            }
            if su != nil, ogeler.count > 1 { ogeler = [UIMenu(options: .displayInline, children: [ogeler[0]])] + Array(ogeler.dropFirst()) }
            tamam(ogeler)
        }
        sayfaMenu.menu = UIMenu(title: "Sayfa", children: [
            turler,
            UIMenu(title: "Görsel ekle", image: UIImage(systemName: "photo.badge.plus"), children: [
                UIAction(title: "Galeriden seç", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.galeriAc() },
                UIAction(title: "Fotoğraf çek", image: UIImage(systemName: "camera")) { [weak self] _ in self?.kameraAc() },
            ]),
            UIMenu(options: .displayInline, children: [
                UIAction(title: "PDF olarak paylaş", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in self?.paylas(sayfaMenu) },
                UIAction(title: "Notları gizle / göster", image: UIImage(systemName: "eye.slash")) { [weak self] _ in self?.notlariDegistir() },
                UIAction(title: "Bu sayfayı sil", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.sayfaSil() },
            ]),
        ])

        kirli = false

        var solDugmeler: [UIView] = [geri, panelDugme]
        if yanYana != nil {
            let y = ikonDugme("rectangle.split.2x1", ad: "Yan yana aç") { [weak self] in self?.kirliyseKaydet(); self?.yanYana?() }
            y.accessibilityIdentifier = "yanYana"
            solDugmeler.append(y)
        }
        let sol = UIStackView(arrangedSubviews: solDugmeler); sol.spacing = 6; sol.alignment = .center
        // Kendi kitaplarda "Burada kaldım" ve "bitti" yok (yalnız hazır kitaplarda)
        let sagDugmeler: [UIView] = kendiPart ? [sayfaMenu, not, kalem, kaydetDugmesi] : [kaldimDugmesi, sayfaMenu, not, kalem, kaydetDugmesi]
        let sag = UIStackView(arrangedSubviews: sagDugmeler); sag.spacing = 6; sag.alignment = .center
        let pilSol = camPil(sol), pilSag = camPil(sag)
        pilKapsayicilar = [pilSol, pilSag]
        for v in [pilSol, pilSag] { v.translatesAutoresizingMaskIntoConstraints = false; ustCubuk.addSubview(v) }
        pilKenarlari()
        NSLayoutConstraint.activate([
            ustCubuk.topAnchor.constraint(equalTo: view.topAnchor),
            ustCubuk.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            ustCubuk.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ustCubuk.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 68),
            pilSol.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 14),
            pilSol.bottomAnchor.constraint(equalTo: ustCubuk.bottomAnchor, constant: -8),
            pilSol.heightAnchor.constraint(equalToConstant: 52),
            pilSag.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14),
            pilSag.centerYAnchor.constraint(equalTo: pilSol.centerYAnchor), pilSag.heightAnchor.constraint(equalToConstant: 52),
            pilSol.trailingAnchor.constraint(lessThanOrEqualTo: pilSag.leadingAnchor, constant: -12),
            cizgi.leadingAnchor.constraint(equalTo: ustCubuk.leadingAnchor),
            cizgi.trailingAnchor.constraint(equalTo: ustCubuk.trailingAnchor),
            cizgi.bottomAnchor.constraint(equalTo: ustCubuk.bottomAnchor),
            cizgi.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
        ])
    }

    private var pilKapsayicilar: [UIView] = []
    private func camPil(_ ic: UIStackView) -> UIVisualEffectView {
        let p = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        p.layer.cornerRadius = 26; p.layer.cornerCurve = .continuous; p.clipsToBounds = true; p.layer.borderWidth = 1
        p.contentView.backgroundColor = Tema.camDolguUI
        ic.translatesAutoresizingMaskIntoConstraints = false
        p.contentView.addSubview(ic)
        NSLayoutConstraint.activate([
            ic.leadingAnchor.constraint(equalTo: p.contentView.leadingAnchor, constant: 10), ic.trailingAnchor.constraint(equalTo: p.contentView.trailingAnchor, constant: -8),
            ic.topAnchor.constraint(equalTo: p.contentView.topAnchor, constant: 5), ic.bottomAnchor.constraint(equalTo: p.contentView.bottomAnchor, constant: -5),
        ])
        return p
    }
    private func pilKenarlari() {
        for v in pilKapsayicilar { v.layer.borderColor = Tema.camKenarUI.resolvedColor(with: traitCollection).cgColor }
    }

    private func ikonDugme(_ sembol: String, ad: String, _ eylem: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system, primaryAction: UIAction { _ in eylem() })
        b.setImage(UIImage(systemName: sembol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)), for: .normal)
        b.accessibilityLabel = ad
        b.toolTip = ad
        b.widthAnchor.constraint(equalToConstant: 42).isActive = true
        b.heightAnchor.constraint(equalToConstant: 42).isActive = true
        return b
    }
    private func ustDugme(_ yazi: String, sembol: String?, _ eylem: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.plain()
        c.title = yazi
        if let s = sembol { c.image = UIImage(systemName: s, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)); c.imagePadding = 4 }
        c.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 10)
        if yazi == "Kaydet" { c = .filled(); c.title = yazi; c.cornerStyle = .capsule; c.baseBackgroundColor = Tema.dolguUI; c.baseForegroundColor = Tema.dolguUstuUI; c.attributedTitle = AttributedString(yazi, attributes: AttributeContainer([.font: Tema.uiArayuz(14, 700)])) }
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in eylem() })
        b.accessibilityIdentifier = yazi
        return b
    }

    private let bilgi = UILabel()
    private func bilgiGoster(_ yazi: String) {
        if bilgi.superview == nil {
            bilgi.font = .systemFont(ofSize: 15, weight: .semibold)
            bilgi.textColor = .systemBackground
            bilgi.backgroundColor = .label
            bilgi.textAlignment = .center
            bilgi.layer.cornerRadius = 16; bilgi.clipsToBounds = true
            view.addSubview(bilgi)
        }
        bilgi.text = yazi
        let boy = bilgi.intrinsicContentSize
        bilgi.frame = CGRect(x: (view.bounds.width - boy.width - 32) / 2, y: view.safeAreaInsets.top + 66, width: boy.width + 32, height: 34)
        bilgi.alpha = 1
        UIView.animate(withDuration: 0.3, delay: 1.4) { self.bilgi.alpha = 0 }
    }
}

// Araç paleti görünürlüğü için görünmez ilk yanıtlayıcı
final class PaletSahibi: UIView {
    override var canBecomeFirstResponder: Bool { true }
}

// Bir PDF sayfasının üstündeki katman: kalem tuvali + yapışkan not rozetleri.
final class SayfaKatmani: UIView {
    let anahtar: String
    let tuval = PKCanvasView()
    var secimSuruyor = false                 // seçim aracı çizimi değiştirirken kayıt olayı bastırılır
    var cizimDegisti: (() -> Void)?          // seçim aracı işini bitirince okuyucuya haber
    var baskaSayfayaBirak: (([PKStroke], CGPoint) -> Bool)?   // seçim başka sayfaya sürüklendi (katman noktası)
    var sekilDuzelt: (() -> Void)?
    lazy var secim = SecimKontrol(katman: self)
    var yaziDegisti: ((YaziKutusu) -> Void)?
    var yaziSilindi: ((String) -> Void)?
    var yaziEkle: ((CGPoint) -> Void)?
    private var yaziGorunumleri: [String: YaziKutusuGorunumu] = [:]
    private let yaziDokunma = UITapGestureRecognizer()
    var resimDegisti: ((ResimKutusu) -> Void)?
    var resimSilindi: ((String) -> Void)?
    private var resimGorunumleri: [String: ResimGorunumu] = [:]
    private let resimIptal = UITapGestureRecognizer()
    private var resimModuAcik = false
    var notAc: ((String) -> Void)?
    var notTasindi: ((String, CGPoint) -> Void)?
    var notPencereyeBirakildi: ((String, CGPoint, UIWindow) -> Void)?
    var notSil: ((String) -> Void)?
    var notlarYenile: (() -> Void)?
    private var rozetler: [String: NotRozeti] = [:]

    init(anahtar: String, sayfaBoyu: CGSize) {
        self.anahtar = anahtar
        super.init(frame: CGRect(origin: .zero, size: sayfaBoyu))
        backgroundColor = .clear
        tuval.backgroundColor = .clear
        tuval.isOpaque = false
        // Kâğıt hep beyaz: koyu arayüzde PencilKit mürekkebi tersine çevirir (siyah → açık gri). Tuval hep açık modda çizer.
        tuval.overrideUserInterfaceStyle = .light
        tuval.isScrollEnabled = false
        tuval.translatesAutoresizingMaskIntoConstraints = false
        tuval.accessibilityIdentifier = "tuval-" + anahtar
        addSubview(tuval)
        yaziDokunma.addTarget(self, action: #selector(yaziDokunuldu(_:)))
        yaziDokunma.delegate = self
        yaziDokunma.isEnabled = false
        addGestureRecognizer(yaziDokunma)
        resimIptal.addTarget(self, action: #selector(resimSecimiKaldir))
        resimIptal.delegate = self
        resimIptal.isEnabled = false
        addGestureRecognizer(resimIptal)
        clipsToBounds = false                    // sürüklenen seçim sayfa kenarında kesilmesin
        let durak = DurakGozcusu(target: nil, action: nil)
        durak.durdu = { [weak self] bas in
            guard let self, self.tuval.tool is PKInkingTool else { return }
            self.secim.sonCizgiyiDuzelt(baslangic: bas)
        }
        tuval.addGestureRecognizer(durak)
        NSLayoutConstraint.activate([
            tuval.topAnchor.constraint(equalTo: topAnchor), tuval.bottomAnchor.constraint(equalTo: bottomAnchor),
            tuval.leadingAnchor.constraint(equalTo: leadingAnchor), tuval.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// PDF görünümü sayfayı büyütünce kalem katmanı da bu oranda yüksek çözünürlükte çizilir (yoksa yazılan çizgi bulanık kalır).
    /// Bellek için tuval başına piksel sayısı sınırlıdır.
    private var cozunurlukOrani: CGFloat = 0
    func cozunurluk(_ istenen: CGFloat) {
        let alan = max(bounds.width * bounds.height, 1)
        let tavan = (12_000_000 / alan).squareRoot()
        let f = max(UIScreen.main.scale, min(istenen, tavan))
        if abs(f - cozunurlukOrani) < 0.15 { return }
        cozunurlukOrani = f
        func uygula(_ v: UIView) { v.contentScaleFactor = f; v.subviews.forEach(uygula) }
        uygula(tuval)
        tuval.setNeedsDisplay()
    }

    // MARK: Görseller (tuvalin ALTINDA durur; üstüne çizilebilir. Yalnız Görsel aracı açıkken dokunulur)
    func resimleriGoster(_ liste: [ResimKutusu]) {
        for v in resimGorunumleri.values { v.removeFromSuperview() }
        resimGorunumleri = [:]
        for m in liste {
            let v = ResimGorunumu(model: m, gorsel: ResimDepo.yukle(m.dosya))
            v.degisti = { [weak self] y in self?.resimDegisti?(y) }
            v.silindi = { [weak self] id in
                self?.resimGorunumleri[id]?.removeFromSuperview(); self?.resimGorunumleri[id] = nil
                self?.resimSilindi?(id)
            }
            v.secildi = { [weak self] id in self?.resimSec(id) }
            v.etkinlestir(resimModuAcik)
            insertSubview(v, at: 0)
            resimGorunumleri[m.id] = v
        }
    }
    func resimModu(_ acik: Bool) {
        resimModuAcik = acik
        tuval.isUserInteractionEnabled = !acik
        resimIptal.isEnabled = acik
        for v in resimGorunumleri.values { v.etkinlestir(acik) }
    }
    func resimSec(_ id: String) { for (k, v) in resimGorunumleri { v.secili = k == id } }
    @objc private func resimSecimiKaldir() { for v in resimGorunumleri.values { v.secili = false } }

    // MARK: Yazı kutuları
    func yaziModu(_ acik: Bool) { yaziDokunma.isEnabled = acik }
    @objc private func yaziDokunuldu(_ g: UITapGestureRecognizer) {
        // Açık bir kutu varsa önce klavyeyi kapat; yoksa dokunulan yere yeni kutu
        if endEditing(true) { return }
        yaziEkle?(g.location(in: self))
    }
    func yaziKutulariniGoster(_ liste: [YaziKutusu], olcek: CGFloat = 1) {
        for v in yaziGorunumleri.values { v.removeFromSuperview() }
        yaziGorunumleri = [:]
        for m in liste {
            let v = YaziKutusuGorunumu(model: m)
            v.olcek = olcek
            v.degisti = { [weak self] yeni in self?.yaziDegisti?(yeni) }
            v.silindi = { [weak self] id in self?.yaziGorunumleri[id] = nil; self?.yaziSilindi?(id) }
            addSubview(v)
            yaziGorunumleri[m.id] = v
        }
    }
    func yaziOdakla(_ id: String) { yaziGorunumleri[id]?.duzenle() }
    func yaziOlcegi(_ o: CGFloat) { for v in yaziGorunumleri.values { v.olcek = o } }

    /// "Burada kaldım" ayracı: sayfanın sağ üst köşesinde küçük renkli şerit (yalnız işaretli sayfada)
    private var ayracGorunumu: UIImageView?
    func ayrac(_ goster: Bool) {
        if !goster { ayracGorunumu?.isHidden = true; return }
        if ayracGorunumu == nil {
            let v = UIImageView(image: UIImage(systemName: "bookmark.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 46, weight: .regular)))
            v.tintColor = Tema.vurguUI
            v.contentMode = .scaleAspectFit
            v.frame = CGRect(x: bounds.width - 76, y: 0, width: 34, height: 52)
            v.autoresizingMask = [.flexibleLeftMargin]
            v.isUserInteractionEnabled = false
            v.accessibilityIdentifier = "ayrac"
            addSubview(v)
            ayracGorunumu = v
        }
        ayracGorunumu?.isHidden = false
        bringSubviewToFront(ayracGorunumu!)
    }

    func notlariGoster(_ notlar: [YapiskanNot], gizli: Bool) {
        for r in rozetler.values { r.removeFromSuperview() }
        rozetler = [:]
        guard !gizli else { return }
        for n in notlar {
            let r = NotRozeti(not: n)
            r.center = CGPoint(x: n.x, y: n.y)
            r.ac = { [weak self] in self?.notAc?(n.id) }
            r.sil = { [weak self] in self?.notSil?(n.id) }
            r.tasindi = { [weak self] p in self?.notTasindi?(n.id, p) }
            r.tasindiPencere = { [weak self] p, w in self?.notPencereyeBirakildi?(n.id, p, w) }
            r.yenile = { [weak self] in self?.notlarYenile?() }
            addSubview(r)
            rozetler[n.id] = r
        }
    }
}

// Yazı kutusu moduyla not rozetleri ve kutular dokunma jestini almasın (boş yere dokununca yeni kutu)
extension SayfaKatmani: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var v: UIView? = touch.view
        while let x = v { if x is YaziKutusuGorunumu || x is NotRozeti || x is ResimGorunumu { return false }; v = x.superview }
        return true
    }
}

// Sayfa üstündeki katlanmış yapışkan not: dokununca açılır, parmakla sürüklenir, basılı tutunca silinir.
final class NotRozeti: UIView, UIContextMenuInteractionDelegate {
    var ac: (() -> Void)?
    var sil: (() -> Void)?
    var tasindi: ((CGPoint) -> Void)?
    var tasindiPencere: ((CGPoint, UIWindow) -> Void)?   // bırakılan nokta pencere koordinatında
    var yenile: (() -> Void)?
    init(not: YapiskanNot) {
        super.init(frame: CGRect(x: 0, y: 0, width: 56, height: 56))
        backgroundColor = NotRenk.renk(not.renk)
        layer.cornerRadius = 6
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22; layer.shadowRadius = 5; layer.shadowOffset = CGSize(width: 0, height: 3)
        transform = CGAffineTransform(rotationAngle: -0.05)
        let ikon = UIImageView(image: UIImage(systemName: (not.yazi.isEmpty && not.cizim == nil) ? "square.and.pencil" : "text.alignleft"))
        ikon.tintColor = UIColor(white: 0.15, alpha: 0.75)
        ikon.frame = bounds.insetBy(dx: 14, dy: 14)
        ikon.contentMode = .scaleAspectFit
        addSubview(ikon)
        // Katlanmış köşe
        let kose = CAShapeLayer()
        let yol = UIBezierPath(); yol.move(to: CGPoint(x: 42, y: 56)); yol.addLine(to: CGPoint(x: 56, y: 42)); yol.addLine(to: CGPoint(x: 42, y: 42)); yol.close()
        kose.path = yol.cgPath; kose.fillColor = UIColor(white: 0, alpha: 0.12).cgColor
        layer.addSublayer(kose)
        accessibilityIdentifier = "not-rozeti"
        isAccessibilityElement = true; accessibilityLabel = "Yapışkan not"
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dokun)))
        let surukle = UIPanGestureRecognizer(target: self, action: #selector(surukle(_:)))
        surukle.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        addGestureRecognizer(surukle)
        addInteraction(UIContextMenuInteraction(delegate: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func dokun() { ac?() }
    /// Sürükleme sırasında rozet pencereye alınır: sayfa kenarında kesilmez, başka sayfanın üstüne kadar götürülebilir.
    private var pencerede = false
    private var pencereOlcegi: CGFloat = 1
    @objc private func surukle(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            guard let w = window, let ust = superview else { return }
            let m = ust.convert(center, to: w)
            pencereOlcegi = max(convert(CGRect(x: 0, y: 0, width: 1, height: 1), to: w).width, 0.2)
            transform = CGAffineTransform(rotationAngle: -0.05).scaledBy(x: pencereOlcegi, y: pencereOlcegi)
            w.addSubview(self); center = m; pencerede = true
        case .changed:
            guard pencerede, let w = window else { return }
            let t = g.translation(in: w)
            center = CGPoint(x: center.x + t.x, y: center.y + t.y)
            g.setTranslation(.zero, in: w)
        case .ended, .cancelled, .failed:
            guard pencerede, let w = window else { return }
            pencerede = false
            let son = center
            removeFromSuperview()
            if g.state == .ended { tasindiPencere?(son, w) }
            else { yenile?() }
        default: break
        }
    }
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [
                UIAction(title: "Aç", image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { _ in self?.ac?() },
                UIAction(title: "Notu sil", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in self?.sil?() },
            ])
        }
    }
}

enum NotRenk {
    static let secenekler: [(String, String)] = [("sari", "ffe27a"), ("pembe", "ffb3c8"), ("mavi", "a8d8ff"), ("yesil", "b5ec9f"), ("turuncu", "ffc58a"), ("mor", "d6c2ff")]
    static func renk(_ ad: String) -> UIColor { UIColor(onaltilik: secenekler.first { $0.0 == ad }?.1 ?? "ffe27a") }
}

// Kullanıcının eklediği boş sayfa: desenli kâğıt (çizgili, kareli, noktalı, düz)
final class BosSayfa: PDFPage {
    enum Desen: String { case cizgili, kareli, noktali, duz }
    let desen: Desen
    init(desen: Desen) {
        self.desen = desen
        super.init()
        setBounds(CGRect(x: 0, y: 0, width: PdfUretici.sayfaGenislik, height: PdfUretici.enAzYukseklik), for: .mediaBox)
    }
    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        let r = bounds(for: box)
        context.setFillColor(UIColor.white.cgColor)
        context.fill(r)
        let aralik: CGFloat = 36
        switch desen {
        case .duz: break
        case .cizgili:
            context.setStrokeColor(UIColor(onaltilik: "c9d3e6").cgColor); context.setLineWidth(0.8)
            var y = r.maxY - 110
            while y > r.minY + 40 { context.move(to: CGPoint(x: r.minX + 48, y: y)); context.addLine(to: CGPoint(x: r.maxX - 48, y: y)); y -= aralik }
            context.strokePath()
            context.setStrokeColor(UIColor(onaltilik: "f2b8b5").cgColor); context.setLineWidth(1)
            context.move(to: CGPoint(x: r.minX + 96, y: r.minY + 30)); context.addLine(to: CGPoint(x: r.minX + 96, y: r.maxY - 30)); context.strokePath()
        case .kareli:
            context.setStrokeColor(UIColor(onaltilik: "dbe2ee").cgColor); context.setLineWidth(0.6)
            var x = r.minX + 24; while x < r.maxX { context.move(to: CGPoint(x: x, y: r.minY)); context.addLine(to: CGPoint(x: x, y: r.maxY)); x += 24 }
            var y = r.minY + 24; while y < r.maxY { context.move(to: CGPoint(x: r.minX, y: y)); context.addLine(to: CGPoint(x: r.maxX, y: y)); y += 24 }
            context.strokePath()
        case .noktali:
            context.setFillColor(UIColor(onaltilik: "b9c3d6").cgColor)
            var y = r.minY + 24
            while y < r.maxY { var x = r.minX + 24; while x < r.maxX { context.fillEllipse(in: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4)); x += 24 }; y += 24 }
        }
    }
}

extension OkuyucuKontrol: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let ip = results.first?.itemProvider else { Tani.yaz("galeri: seçim boş"); return }
        // loadObject(UIImage) HEIC/iCloud fotoğraflarda sessizce boş dönebiliyor; ham veriyi isteyip kendimiz çözüyoruz
        ip.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] veri, hata in
            let img = veri.flatMap { UIImage(data: $0) }
            DispatchQueue.main.async {
                guard let img else {
                    Tani.yaz("galeri: görsel okunamadı", hata?.localizedDescription ?? "veri yok")
                    self?.bilgiGoster("Görsel okunamadı" + (hata.map { " · \($0.localizedDescription)" } ?? ""))
                    return
                }
                self?.resmiYerlestir(img)
            }
        }
    }
}
extension OkuyucuKontrol: UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        if let img = info[.originalImage] as? UIImage { resmiYerlestir(img) }
    }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { picker.dismiss(animated: true) }
}

// SwiftUI köprüsü
struct OkuyucuEkrani: UIViewControllerRepresentable {
    let partOzet: PartOzet
    let part: Part
    let kapat: () -> Void
    var atla: ((String, String) -> Void)? = nil
    var hedef: String? = nil
    var yanYana: (() -> Void)? = nil
    var ikinciBolme = false
    func makeUIViewController(context: Context) -> OkuyucuKontrol {
        let k = OkuyucuKontrol(partOzet: partOzet, part: part)
        k.kapat = kapat
        k.atla = atla
        k.acilisHedefi = hedef
        k.yanYana = yanYana
        k.ikinciBolme = ikinciBolme
        return k
    }
    func updateUIViewController(_ uiViewController: OkuyucuKontrol, context: Context) {}
}
