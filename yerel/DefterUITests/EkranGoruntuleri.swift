import XCTest

// Simülatörde örnek içerikle uygulamayı gezer, her adımda ekran görüntüsü ekler (CI artifact'ına çıkarılır).
final class EkranGoruntuleri: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-ornek", "-tema", "acik", "-duzen", "kartlar"]
    }

    private func cek(_ ad: String) {
        let e = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        e.name = ad
        e.lifetime = .keepAlways
        add(e)
    }

    func testGezinti() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["kitap-fizyoloji"].firstMatch.waitForExistence(timeout: 15))
        cek("01-kutuphane-dikey")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        cek("02-kutuphane-yatay")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)

        let kitap = app.buttons["kitap-fizyoloji"].firstMatch
        XCTAssertTrue(kitap.waitForExistence(timeout: 5))
        kitap.tap()
        if !app.buttons["bolum-1"].waitForExistence(timeout: 3) { kitap.tap() }
        XCTAssertTrue(app.buttons["bolum-1"].waitForExistence(timeout: 5))
        cek("03-kitap-bolumler")
        app.buttons["bolum-1"].tap()
        XCTAssertTrue(app.buttons["part-01"].waitForExistence(timeout: 5))
        cek("04-bolum-partlar")

        app.buttons["part-01"].tap()
        XCTAssertTrue(app.buttons["geri"].waitForExistence(timeout: 10))
        sleep(6)   // PDF cihazda basılıyor
        cek("05-okuyucu-dikey")

        // Örnek modda tuval her girdiyi kabul eder: parmakla bir çizgi çiz
        let pdf = app.otherElements.matching(identifier: "tuval-b0").firstMatch
        if pdf.waitForExistence(timeout: 5) {
            let bas = pdf.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.75))
            let son = pdf.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.8))
            bas.press(forDuration: 0.1, thenDragTo: son)
            sleep(1)
        }
        cek("06-okuyucu-cizim")

        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        cek("07-okuyucu-yatay")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)

        app.buttons["notEkle"].tap()
        sleep(2)
        cek("08-yapiskan-not-acik")
        if app.buttons["notBitti"].waitForExistence(timeout: 3) { app.buttons["notBitti"].tap() }
        sleep(1)
        cek("09-yapiskan-not-rozet")

        app.buttons["sayfaMenu"].tap()
        sleep(1)
        cek("10-sayfa-menusu")
        if app.buttons["Çizgili sayfa ekle"].exists { app.buttons["Çizgili sayfa ekle"].tap() }
        sleep(2)
        cek("11-cizgili-sayfa")

        app.buttons["geri"].tap()
        sleep(1)
        cek("12-kayit-sorusu")
        if app.buttons["Kaydet"].exists { app.alerts.buttons["Kaydet"].firstMatch.tap() }
        sleep(1)
        cek("13-kayit-sonrasi")
    }
    // Koyu tema: her ekranı yatayda gezip görüntüle (açık tema testGezinti'de görüntülenir)
    func testKoyuTema() throws {
        app.launchArguments = ["-ornek", "-tema", "koyu", "-duzen", "kartlar"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["kitap-fizyoloji"].firstMatch.waitForExistence(timeout: 15))
        sleep(1)
        cek("k1-kutuphane-yatay")
        let kitap = app.buttons["kitap-fizyoloji"].firstMatch
        if kitap.waitForExistence(timeout: 5) { kitap.tap() }
        if !app.buttons["bolum-1"].waitForExistence(timeout: 3) { kitap.tap() }
        sleep(1)
        cek("k2-kitap-yatay")
        if app.buttons["bolum-1"].exists { app.buttons["bolum-1"].tap() }
        sleep(1)
        cek("k3-bolum-yatay")
        if app.buttons["part-01"].waitForExistence(timeout: 5) { app.buttons["part-01"].tap() }
        sleep(7)
        cek("k4-okuyucu-yatay")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        cek("k5-okuyucu-dikey")
    }

    // Sade düzen (R11, varsayılan): ana sayfa, arama, kendi defter, kitap/bölüm, okuyucu, Ayarlar
    func testSadeDuzen() throws {
        app.launchArguments = ["-ornek", "-duzen", "sade"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["kitap-fizyoloji"].firstMatch.waitForExistence(timeout: 15))
        sleep(1)
        cek("s1-ana-dikey")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        cek("s2-ana-yatay")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        // Yeni not → kendi defter
        app.buttons["yeniKitap"].firstMatch.tap()
        let cizgili = app.buttons["Çizgili defter"]
        if cizgili.waitForExistence(timeout: 5) {
            cizgili.tap()
            let alan = app.alerts.textFields.firstMatch
            if alan.waitForExistence(timeout: 5) { alan.typeText("Dalgalar"); app.alerts.buttons["Tamam"].tap() }
        }
        let defter = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'kitap-k-'")).firstMatch
        XCTAssertTrue(defter.waitForExistence(timeout: 5))
        defter.tap()
        XCTAssertTrue(app.buttons["geri"].waitForExistence(timeout: 10))
        sleep(3)
        cek("s3-okuyucu-defter")
        app.buttons["geri"].tap()
        sleep(1)
        if app.alerts.buttons["Kaydet"].firstMatch.exists { app.alerts.buttons["Kaydet"].firstMatch.tap() }
        sleep(1)
        cek("s4-ana-kaldigin-yer")
        // Arama
        app.buttons["ara"].firstMatch.tap()
        let ara = app.textFields["aramaAlani"]
        if ara.waitForExistence(timeout: 3) { ara.typeText("fiz") }
        sleep(1)
        cek("s5-arama")
        app.buttons["ara"].firstMatch.tap()
        sleep(1)
        // Hazır kitap → bölüm → part
        let kitap = app.buttons["kitap-fizyoloji"].firstMatch
        kitap.tap()
        if !app.buttons["bolum-1"].waitForExistence(timeout: 3) { kitap.tap() }
        sleep(1)
        cek("s6-kitap")
        if app.buttons["bolum-1"].exists { app.buttons["bolum-1"].tap() }
        sleep(1)
        cek("s7-bolum")
        if app.buttons["part-01"].waitForExistence(timeout: 5) { app.buttons["part-01"].tap() }
        sleep(7)
        cek("s8-okuyucu-hazir")
        if app.buttons["geri"].exists { app.buttons["geri"].tap() }
        sleep(1)
        if app.alerts.buttons["Kaydet"].firstMatch.exists { app.alerts.buttons["Kaydet"].firstMatch.tap() }
        if app.buttons["geri-liste"].firstMatch.waitForExistence(timeout: 3) { app.buttons["geri-liste"].firstMatch.tap() }
        sleep(1)
        if app.buttons["geri-liste"].firstMatch.exists { app.buttons["geri-liste"].firstMatch.tap() }
        sleep(1)
        app.buttons["ayarlar"].firstMatch.tap()
        sleep(2)
        cek("s9-ayarlar")
    }

    // Sade düzen iç ekranlar (2026-11-27 Kağan: "her ekranı kontrol et"): klasör, alt klasör, kendi defter okuyucusu ve panelleri
    func testSadeIc() throws {
        app.launchArguments = ["-ornek", "-duzen", "sade"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["yeniKitap"].firstMatch.waitForExistence(timeout: 15))
        func adGir(_ ad: String) {
            let alan = app.alerts.textFields.firstMatch
            if alan.waitForExistence(timeout: 5) { alan.typeText(ad); app.alerts.buttons["Tamam"].tap() }
        }
        app.buttons["yeniKitap"].firstMatch.tap()
        let klasor = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Klasör'")).firstMatch
        XCTAssertTrue(klasor.waitForExistence(timeout: 5))
        cek("x0-yeni-menu")
        klasor.tap(); adGir("Dersler")
        let k = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'kitap-k-'")).firstMatch
        XCTAssertTrue(k.waitForExistence(timeout: 5))
        k.tap()
        XCTAssertTrue(app.buttons["klasorEkle"].firstMatch.waitForExistence(timeout: 10))
        sleep(1); cek("x1-bos-klasor")
        app.buttons["klasorEkle"].firstMatch.tap()
        if app.buttons["Alt klasör"].waitForExistence(timeout: 3) { app.buttons["Alt klasör"].tap(); adGir("Vize") }
        app.buttons["klasorEkle"].firstMatch.tap()
        if app.buttons["Çizgili defter"].waitForExistence(timeout: 3) { app.buttons["Çizgili defter"].tap(); adGir("Dalgalar") }
        sleep(1); cek("x2-klasor")
        let alt = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'altklasor-'")).firstMatch
        if alt.waitForExistence(timeout: 3) {
            alt.tap(); sleep(1); cek("x3-alt-klasor")
            if app.buttons["geri-liste"].firstMatch.exists { app.buttons["geri-liste"].firstMatch.tap(); sleep(1) }
        }
        let oge = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'k-'")).firstMatch
        XCTAssertTrue(oge.waitForExistence(timeout: 5))
        oge.tap()
        XCTAssertTrue(app.buttons["geri"].waitForExistence(timeout: 10))
        sleep(3); cek("x4-okuyucu")
        if app.buttons["arac-kalem"].exists {
            app.buttons["arac-kalem"].tap(); sleep(1); app.buttons["arac-kalem"].tap(); sleep(1)
            cek("x5-renk-paneli")
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap(); sleep(1)
        }
        if app.buttons["sayfaMenu"].exists {
            app.buttons["sayfaMenu"].tap(); sleep(1); cek("x6-sayfa-menusu")
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap(); sleep(1)
        }
        if app.buttons["icindekiler"].exists {
            app.buttons["icindekiler"].tap(); sleep(1); cek("x7-icindekiler")
            app.buttons["icindekiler"].tap(); sleep(1)
        }
        if app.buttons["notEkle"].exists {
            app.buttons["notEkle"].tap(); sleep(2); cek("x8-not-editoru")
            if app.buttons["notBitti"].waitForExistence(timeout: 3) { app.buttons["notBitti"].tap(); sleep(1) }
        }
        if app.buttons["yanYana"].exists {
            app.buttons["yanYana"].tap(); sleep(2); cek("x9-yanyana-secici")
            let vaz = app.buttons["Vazgeç"]
            if vaz.waitForExistence(timeout: 3) { vaz.tap(); sleep(1) }
        }
        app.buttons["geri"].tap(); sleep(1)
        if app.alerts.buttons["Kaydet"].firstMatch.exists { app.alerts.buttons["Kaydet"].firstMatch.tap() }
        sleep(1); cek("x10-kayit-sonrasi")
    }

    // Kendi kitabını oluştur: yeni kitap menüsü → defter türü → ad → doğrudan okuyucu (bölüm/part adımı yok)
    func testKendiKitap() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["yeniKitap"].waitForExistence(timeout: 15))
        app.buttons["yeniKitap"].tap()
        let kareli = app.buttons["Kareli defter"]
        XCTAssertTrue(kareli.waitForExistence(timeout: 5))
        cek("k0-yeni-kitap-menusu")
        kareli.tap()
        let alan = app.alerts.textFields.firstMatch
        XCTAssertTrue(alan.waitForExistence(timeout: 5))
        alan.typeText("Kimya")
        cek("k1-kitap-adi")
        app.alerts.buttons["Tamam"].tap()
        let kitap = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'kitap-k-'")).firstMatch
        XCTAssertTrue(kitap.waitForExistence(timeout: 5))
        cek("k2-kutuphane")
        kitap.tap()
        XCTAssertTrue(app.buttons["geri"].waitForExistence(timeout: 10))
        sleep(3)
        cek("k6-okuyucu")
    }
}

// Yedek mantığı: geçici klasörlerde yedekle → sil → geri yükle → karşılaştır (uygulama kendi sınavını çalıştırır)
final class YedekSinavi: XCTestCase {
    func testYedekGeriYukleme() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-yedekTesti"]
        app.launch()
        let sonuc = app.staticTexts["yedek-sonuc"]
        XCTAssertTrue(sonuc.waitForExistence(timeout: 20))
        let ek = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); ek.name = "yedek-sinavi"; ek.lifetime = .keepAlways; add(ek)
        XCTAssertEqual(sonuc.label, "YEDEK-TEST: TAMAM")
    }
}

// Vision ile metin tanıma sınavı: desteklenen diller ve el yazısı benzeri yazı tipiyle tanıma sonucu ekran görüntüsünde görünür
final class OcrSinavi: XCTestCase {
    func testOcr() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ocrTesti"]
        app.launch()
        let sonuc = app.descendants(matching: .any)["ocr-sonuc"].firstMatch
        XCTAssertTrue(sonuc.waitForExistence(timeout: 20))
        sleep(12)
        let ek = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); ek.name = "ocr-sonucu"; ek.lifetime = .keepAlways; add(ek)
        let ek2 = XCTAttachment(string: sonuc.label); ek2.name = "ocr-metin"; ek2.lifetime = .keepAlways; add(ek2)
        XCTAssertFalse(sonuc.label.contains("çalışıyor"))
    }
}

// Kalem çubuğu, çizim, çizgiye dokunarak seçme, silme ve yazı kutusu (örnek modda parmak çizebilir)
final class KalemSinavi: XCTestCase {
    var app: XCUIApplication!
    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-ornek", "-tema", "acik", "-duzen", "kartlar"]
    }
    private func cek(_ ad: String) {
        let e = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); e.name = ad; e.lifetime = .keepAlways; add(e)
    }
    func testCizimSecimYazi() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["yeniKitap"].waitForExistence(timeout: 15))
        app.buttons["yeniKitap"].tap()
        app.buttons["Düz defter"].tap()
        let alan = app.alerts.textFields.firstMatch
        XCTAssertTrue(alan.waitForExistence(timeout: 5))
        alan.typeText("Deneme")
        app.alerts.buttons["Tamam"].tap()
        let kitap = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'kitap-k-'")).firstMatch
        XCTAssertTrue(kitap.waitForExistence(timeout: 5))
        kitap.tap()
        XCTAssertTrue(app.buttons["geri"].waitForExistence(timeout: 10))
        sleep(3)
        // PDFKit sayfa katmanlarını erişilebilirlik ağacında göstermez; pencere koordinatlarıyla çalışılır
        let pencere = app.windows.firstMatch
        func nokta(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { pencere.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        XCTAssertTrue(app.buttons["arac-kalem"].waitForExistence(timeout: 5), "kalem çubuğu yok")
        app.buttons["arac-kalem"].tap()
        nokta(0.45, 0.35).press(forDuration: 0.1, thenDragTo: nokta(0.75, 0.40))
        sleep(1); cek("t1-cizim")
        app.buttons["arac-kalem"].tap(); sleep(1); cek("t2-renk-paneli")
        if app.buttons["renk-2"].exists { app.buttons["renk-2"].tap() }
        app.buttons["arac-sec"].tap()
        nokta(0.60, 0.375).tap()
        sleep(1); cek("t3-secim")
        if app.buttons["secim-sil"].exists { app.buttons["secim-sil"].tap() }
        sleep(1); cek("t4-silindi")
        app.buttons["arac-metin"].tap()
        nokta(0.50, 0.60).tap()
        sleep(2)
        // Sayfa katmanı erişilebilirlikte görünmediği için klavye odağı sorgulanamaz; yalnız ekran görüntüsü alınır
        sleep(1); cek("t5-yazi-kutusu")
        XCTAssertTrue(app.buttons["arac-metin"].exists)
    }
}

// Tur 5: klasör sistemi, serbest renk, çubuğu taşıma, sayfa paneli (ad değiştir), gezin ve görsel araçları
final class Tur5Sinavi: XCTestCase {
    var app: XCUIApplication!
    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-ornek", "-tema", "acik", "-duzen", "kartlar"]
    }
    private func cek(_ ad: String) {
        let e = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); e.name = ad; e.lifetime = .keepAlways; add(e)
    }
    // Kağan 2026-12-12: defter/PDF'i klasöre taşıma + Paylaş → Mürekkep'te "nereye kaydedilsin?"
    func testTasiVeIceAktar() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-iceAktarTesti"]
        app.launch()
        // 1) Paylaşımla gelen PDF: önce sorar
        let kaydet = app.buttons["iceAktarKaydet"]
        XCTAssertTrue(kaydet.waitForExistence(timeout: 15), "Nereye kaydedilsin penceresi açılmadı")
        cek("t1-ice-aktar-soru")
        // yeni klasör aç ve onu seç
        app.buttons["hedefYeniKlasor"].tap()
        let alan = app.alerts.textFields.firstMatch
        XCTAssertTrue(alan.waitForExistence(timeout: 5)); alan.typeText("Dalgalar"); app.alerts.buttons["Tamam"].tap()
        sleep(1); cek("t2-yeni-klasor-secili")
        kaydet.tap()
        let klasor = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'kitap-k-'")).firstMatch
        XCTAssertTrue(klasor.waitForExistence(timeout: 5))
        sleep(1); cek("t3-kaydedildi")
        // 2) Ana sayfada yeni defter → Taşı… → Dalgalar
        app.buttons["yeniKitap"].tap()
        app.buttons["Çizgili defter"].tap()
        let a2 = app.alerts.textFields.firstMatch
        XCTAssertTrue(a2.waitForExistence(timeout: 5)); a2.typeText("Hafta 5"); app.alerts.buttons["Tamam"].tap()
        sleep(1)
        let defter = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'kitap-k-' AND label CONTAINS 'Hafta 5'")).firstMatch
        XCTAssertTrue(defter.waitForExistence(timeout: 5), "Yeni defter görünmedi")
        defter.press(forDuration: 1.2)
        let tasi = app.buttons["Taşı…"]
        XCTAssertTrue(tasi.waitForExistence(timeout: 5), "Taşı menüsü yok")
        cek("t4-tasi-menusu")
        tasi.tap()
        let hedef = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tasi-k-'")).firstMatch
        XCTAssertTrue(hedef.waitForExistence(timeout: 5), "Taşı hedefleri yok")
        cek("t5-tasi-hedefleri")
        hedef.tap()
        sleep(1)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Hafta 5'")).firstMatch.exists, "Defter ana sayfada kaldı")
        cek("t6-tasindi-ana-sayfa")
        // 3) Klasörün içinde ikisi de olmalı
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'kitap-k-'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["klasorEkle"].waitForExistence(timeout: 10))
        sleep(1); cek("t7-klasor-icerigi")
        XCTAssertTrue(app.staticTexts["Hafta 5"].exists || app.buttons.matching(NSPredicate(format: "label CONTAINS 'Hafta 5'")).firstMatch.exists, "Taşınan defter klasörde yok")
        XCTAssertTrue(app.staticTexts["Dalgalar notları"].exists || app.buttons.matching(NSPredicate(format: "label CONTAINS 'Dalgalar notları'")).firstMatch.exists, "Gelen PDF klasörde yok")
    }

    func testKlasorVeOkuyucu() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["yeniKitap"].waitForExistence(timeout: 15))
        app.buttons["yeniKitap"].tap()
        let klasor = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Klasör'")).firstMatch
        XCTAssertTrue(klasor.waitForExistence(timeout: 5))
        cek("u0-yeni-menu")
        klasor.tap()
        let alan = app.alerts.textFields.firstMatch
        XCTAssertTrue(alan.waitForExistence(timeout: 5))
        alan.typeText("Elektronik")
        app.alerts.buttons["Tamam"].tap()
        let kitap = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'kitap-k-'")).firstMatch
        XCTAssertTrue(kitap.waitForExistence(timeout: 5))
        kitap.tap()
        XCTAssertTrue(app.buttons["klasorEkle"].waitForExistence(timeout: 10))
        cek("u1-bos-klasor")
        // alt klasör
        app.buttons["klasorEkle"].tap()
        app.buttons["Alt klasör"].tap()
        let a2 = app.alerts.textFields.firstMatch
        XCTAssertTrue(a2.waitForExistence(timeout: 5)); a2.typeText("Vize"); app.alerts.buttons["Tamam"].tap()
        // çizgili defter
        app.buttons["klasorEkle"].tap()
        app.buttons["Çizgili defter"].tap()
        let a3 = app.alerts.textFields.firstMatch
        XCTAssertTrue(a3.waitForExistence(timeout: 5)); a3.typeText("Ders notları"); app.alerts.buttons["Tamam"].tap()
        sleep(1); cek("u2-klasor-icerigi")
        let oge = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'k-'")).firstMatch
        XCTAssertTrue(oge.waitForExistence(timeout: 5))
        oge.tap()
        XCTAssertTrue(app.buttons["geri"].waitForExistence(timeout: 10))
        sleep(3)
        cek("u3-okuyucu")
        // renk paneli + serbest renk
        app.buttons["arac-kalem"].tap(); sleep(1)
        cek("u4-renk-paneli")
        if app.buttons["renk-ozel"].exists {
            app.buttons["renk-ozel"].tap(); sleep(2); cek("u5-renk-secici")
            let alan = app.descendants(matching: .any)["renk-alani"]
            if alan.exists { alan.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.25)).tap(); sleep(1); cek("u5b-renk-secildi") }
            if app.buttons["renk-tamam"].exists { app.buttons["renk-tamam"].tap(); sleep(1); cek("u5c-renk-tamam") }
        }
        // sayfaya dokununca panel kapanmalı
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap(); sleep(1)
        cek("u6-panel-kapandi")
        // çubuğu sağa taşı
        let tut = app.descendants(matching: .any)["kalemTutamac"]
        if tut.exists {
            tut.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.2, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)))
            sleep(2); cek("u7-cubuk-sagda")
            app.descendants(matching: .any)["kalemTutamac"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.2, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.05)))
            sleep(2); cek("u8-cubuk-sol-ust")
        }
        // araçlar
        if app.buttons["arac-gezin"].exists { app.buttons["arac-gezin"].tap(); sleep(1); cek("u9-gezin") }
        if app.buttons["arac-resim"].exists {
            app.buttons["arac-resim"].tap(); sleep(1); cek("u10-resim-araci")
            // Görsel düğmesi (34173f4'ten beri) kendi menüsünü açar; açık kalırsa ekranın geri kalanını kilitler, kapat
            if app.buttons["Galeriden seç"].exists { app.tap(); sleep(1) }
        }
        // görsel ekle: sayfa menüsü → Görsel ekle → Galeriden seç, seçici açılmalı
        app.buttons["sayfaMenu"].tap(); sleep(1)
        let gorsel = app.buttons["Görsel ekle"]
        XCTAssertTrue(gorsel.waitForExistence(timeout: 5), "Görsel ekle menüsü yok")
        cek("u10b-sayfa-menusu")
        gorsel.tap(); sleep(1)
        let galeri = app.buttons["Galeriden seç"]
        XCTAssertTrue(galeri.waitForExistence(timeout: 5), "Galeriden seç yok")
        cek("u10c-gorsel-alt-menu")
        galeri.tap(); sleep(3)
        cek("u10d-galeri-acildi")
        let kapat = app.buttons["Cancel"].exists ? app.buttons["Cancel"] : app.buttons["İptal"]
        XCTAssertTrue(kapat.waitForExistence(timeout: 5), "Galeri seçici açılmadı")
        kapat.tap(); sleep(1)
        // sayfa paneli + ad değiştir
        app.buttons["icindekiler"].tap(); sleep(1)
        app.buttons["sayfaMenu"].tap(); sleep(1)
        // Tur 6'dan beri etiket "Çizgili sayfa ekle (bu sayfa gibi)" olabilir; başlangıçla eşle, menü açık kalmasın
        let cizgili = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Çizgili sayfa ekle'")).firstMatch
        if cizgili.waitForExistence(timeout: 2) { cizgili.tap(); sleep(1) }
        cek("u11-sayfa-paneli")
        let menu = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sayfa-menu-'")).firstMatch
        if menu.exists {
            menu.tap(); sleep(1); cek("u12-sayfa-menusu")
            if app.buttons["Adı değiştir"].exists {
                app.buttons["Adı değiştir"].tap()
                let t = app.alerts.textFields.firstMatch
                if t.waitForExistence(timeout: 3) { t.clearAndTypeText("Giriş"); app.alerts.buttons["Tamam"].tap() }
                sleep(1); cek("u13-sayfa-adi")
            }
        }
    }
}

extension XCUIElement {
    func clearAndTypeText(_ metin: String) {
        guard let eski = value as? String, !eski.isEmpty else { typeText(metin); return }
        tap()
        typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: eski.count))
        typeText(metin)
    }
}

// Tur 6 (2026-11-17): yan panel kapalı başlar, şekil tanıma (bekle-kaldır), yan yana görünüm, büyük not editörü, sayfa menüsü
final class Tur6Sinavi: XCTestCase {
    var app: XCUIApplication!
    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-ornek", "-tema", "acik", "-duzen", "kartlar"]
    }
    private func cek(_ ad: String) {
        let e = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); e.name = ad; e.lifetime = .keepAlways; add(e)
    }
    private func partAc() {
        let kitap = app.buttons["kitap-fizyoloji"].firstMatch
        XCTAssertTrue(kitap.waitForExistence(timeout: 15))
        kitap.tap()
        if !app.buttons["bolum-1"].waitForExistence(timeout: 3) { kitap.tap() }
        XCTAssertTrue(app.buttons["bolum-1"].waitForExistence(timeout: 5))
        app.buttons["bolum-1"].tap()
        XCTAssertTrue(app.buttons["part-01"].waitForExistence(timeout: 5))
        app.buttons["part-01"].tap()
        XCTAssertTrue(app.buttons["geri"].waitForExistence(timeout: 10))
        sleep(6)
    }
    func testTur6() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        partAc()
        cek("v1-okuyucu-yatay-panel-kapali")

        // Şekil tanıma: eğri çizgi çiz, sonunda kalemi kaldırmadan bekle, kaldır → düz çizgi olmalı
        // Kimlik "tuval-<sayfa anahtarı>"; tür (other/scrollView) ve anahtar biçimi değişebilir
        let tuval = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tuval-'")).firstMatch
        if tuval.waitForExistence(timeout: 5) {
            let a = tuval.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.55))
            let b = tuval.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.62))
            a.press(forDuration: 0.1, thenDragTo: b, withVelocity: .slow, thenHoldForDuration: 1.0)
            sleep(2)
            cek("v2-sekil-cizgi-duzeldi")
            // bekleme YOK → olduğu gibi kalmalı
            let c = tuval.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.72))
            let d = tuval.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.80))
            c.press(forDuration: 0.1, thenDragTo: d)
            sleep(2)
            cek("v3-beklemeden-cizgi")
        }

        // Sayfa menüsü
        app.buttons["sayfaMenu"].tap(); sleep(1)
        cek("v4-sayfa-menusu")
        app.tap(); sleep(1)
        if app.buttons["Çizgili sayfa ekle"].exists { app.buttons["Çizgili sayfa ekle"].tap(); sleep(2) }

        // Not editörü (büyük, tek kalem çubuğu, "Bitti" bölünmemeli)
        app.buttons["notEkle"].tap(); sleep(2)
        cek("v5-not-editoru")
        if app.buttons["notBitti"].waitForExistence(timeout: 3) { app.buttons["notBitti"].tap() }
        sleep(1)

        // Yan yana
        XCTAssertTrue(app.buttons["yanYana"].waitForExistence(timeout: 5))
        app.buttons["yanYana"].tap(); sleep(2)
        cek("v6-yanyana-secici")
        let secim = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'yanyana-'")).firstMatch
        if secim.waitForExistence(timeout: 5) {
            secim.tap(); sleep(7)
            cek("v7-yanyana")
            let yon = app.buttons["bolmeYonu"]
            XCTAssertTrue(yon.waitForExistence(timeout: 5), "Bölme yön düğmesi yok")
            XCTAssertEqual(yon.label, "Üst üste yap")
            yon.tap(); sleep(3); cek("v8-ustuste")
            // Geçiş gerçekten oldu mu: düğmenin etiketi tersine döner
            XCTAssertEqual(app.buttons["bolmeYonu"].label, "Yan yana yap", "Üst üste geçişi olmadı")
            let ayirici = app.descendants(matching: .any)["bolmeAyirici"]
            if ayirici.waitForExistence(timeout: 3) {
                let s = ayirici.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                s.press(forDuration: 0.2, thenDragTo: s.withOffset(CGVector(dx: 0, dy: -150)))
                sleep(2); cek("v9-boyut-degisti")
            }
            if app.buttons["bolmeKapat"].exists { app.buttons["bolmeKapat"].tap(); sleep(2); cek("v10-bolme-kapandi") }
        }
        XCUIDevice.shared.orientation = .portrait
    }
}
