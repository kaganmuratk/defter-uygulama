import SwiftUI

// Sade düzen (R11) ortak parçaları: iç ekranlar (kitap, bölüm, klasör) ana sayfanın diliyle kurulur.
// 2026-11-27 Kağan: "her ekranda ilk baştaki tema gibi olsun, daha sade, premium, gereksiz açıklama yok; kitap amblemleri istemiyorum".
// Kalıp: solda sönük geri yazısı · ortada "Ad," + yeşil italik tek kelime · altında küçük sönük bilgi · tek camsı kutuda satırlar.

/// Ana sayfadaki başlığın küçük kardeşi: "Fizyolojiye giriş," / *bölüm 1.*
struct SadeBaslik: View {
    let ust: String
    let alt: String
    var not: String?
    var boy: CGFloat = 46
    var body: some View {
        VStack(spacing: 0) {
            Text(ust + ",")
                .font(.system(size: boy, weight: .semibold)).tracking(-boy * 0.045)
                .foregroundStyle(Tema.murekkep)
            Text(alt)
                .font(Tema.italik(boy * 1.06)).tracking(-boy * 0.01)
                .foregroundStyle(LinearGradient(colors: [Color(UIColor(onaltilik: "9fdcbf")), Color(UIColor(onaltilik: "4fe3a8"))], startPoint: .leading, endPoint: .trailing))
            if let n = not {
                Text(n).font(.system(size: 15)).tracking(-0.15).monospacedDigit().foregroundStyle(Tema.soluk).padding(.top, 14)
            }
        }
        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.5)
        .frame(maxWidth: .infinity)
    }
}

/// İç ekran iskeleti: geri + başlık + içerik (ana sayfayla aynı genişlik ve kenar payı)
struct SadeSayfa<Icerik: View>: View {
    let geri: String
    let ust: String
    let alt: String
    var not: String?
    @ViewBuilder var icerik: Icerik
    var body: some View {
        GeometryReader { g in
            let dar = g.size.width < 720
            ScrollView {
                VStack(spacing: 0) {
                    HStack { GeriDugmesi(ad: geri); Spacer() }
                    SadeBaslik(ust: ust, alt: alt, not: not, boy: dar ? 34 : 46)
                        .padding(.top, dar ? 28 : max(36, g.size.height * 0.06)).padding(.bottom, dar ? 36 : 52)
                    icerik
                }
                .frame(maxWidth: 880).frame(maxWidth: .infinity)
                .padding(.horizontal, dar ? 16 : 32).padding(.top, 18).padding(.bottom, 64)
            }
        }
    }
}

/// Tek camsı kutu: üstte küçük sönük başlık (sağda isteğe bağlı + düğmesi), altında satırlar
struct SadeKutu<Sag: View, Icerik: View>: View {
    let baslik: String
    let sag: Sag
    let icerik: Icerik
    init(baslik: String, @ViewBuilder sag: () -> Sag, @ViewBuilder icerik: () -> Icerik) {
        self.baslik = baslik; self.sag = sag(); self.icerik = icerik()
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(baslik).font(.system(size: 12, weight: .medium)).foregroundStyle(Tema.soluk)
                Spacer()
                sag
            }
            .padding(.leading, 22).padding(.trailing, 12).frame(height: 50)
            Rectangle().fill(Tema.camKenar).frame(height: 1)
            icerik
        }
        .camYuzey(20)
    }
}

/// Kutu başlığındaki küçük + (ana sayfadaki dişliyle aynı boy)
struct SadeArti: View {
    var body: some View {
        Image(systemName: "plus").font(.system(size: 15, weight: .regular)).foregroundStyle(Tema.soluk)
            .frame(width: 34, height: 34).contentShape(Rectangle())
    }
}

struct SadeBos: View {
    let yazi: String
    var body: some View {
        Text(yazi).font(.system(size: 14)).foregroundStyle(Tema.soluk)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).frame(height: 60)
    }
}

/// Satır: [no | simge] ad ……… sağ bilgi. Vurgulu satır (kalınan yer) yeşil nokta + hafif yeşil ışık.
struct SadeSatir: View {
    var no: String?
    var simge: String?
    let ad: String
    var sag: String?
    var vurgulu = false
    var sagVurgulu = false
    var ayirici = false
    var sonuk = false
    var body: some View {
        VStack(spacing: 0) {
            if ayirici { Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1) }
            HStack(spacing: 14) {
                if let n = no {
                    Text(n).font(.system(size: 13, weight: .medium)).monospacedDigit()
                        .foregroundStyle(vurgulu ? Tema.yesil : Tema.soluk).frame(minWidth: 20, alignment: .leading)
                } else if let s = simge {
                    Image(systemName: s).font(.system(size: 13)).foregroundStyle(Tema.soluk).frame(width: 20, alignment: .leading)
                }
                Text(ad).font(.system(size: 16, weight: .medium)).tracking(-0.24).foregroundStyle(Tema.murekkep)
                    .lineLimit(1).multilineTextAlignment(.leading)
                Spacer(minLength: 12)
                if vurgulu {
                    Circle().fill(Tema.yesil).frame(width: 6, height: 6).shadow(color: Tema.yesil.opacity(0.9), radius: 6)
                }
                if let s = sag {
                    Text(s).font(.system(size: 13)).monospacedDigit().foregroundStyle(sagVurgulu ? Tema.yesil : Tema.soluk)
                }
            }
            .padding(.horizontal, 22).frame(minHeight: 60)
            .background {
                if vurgulu { LinearGradient(colors: [Color(red: 46/255, green: 229/255, blue: 157/255).opacity(0.08), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.6, y: 0.5)) }
            }
            .opacity(sonuk ? 0.45 : 1)
        }
        .contentShape(Rectangle())
    }
}

/// Part / defter / PDF satırı. Hazır kitapta: no + durum (kalınan yer, bitti, yazılıyor). Kendi öğede: yalnız ad + sayfa sayısı.
struct SadePartSatiri: View {
    @EnvironmentObject var icerik: IcerikYonetici
    let part: PartOzet
    let ac: (PartOzet) -> Void
    var ayirici = false
    var body: some View {
        let kendi = part.id.hasPrefix("k-")
        let durum = icerik.ilerleme[part.id]?.durum
        let yarim = !kendi && durum == "yarim"
        let sag: String? = {
            if kendi {
                if KendiDepo.meta[part.id]?.pdf == true { return "PDF" }
                return PartBilgisi.bolumSayisi(part.id).map { "\($0) sayfa" }
            }
            if !part.hazir { return "yazılıyor" }
            if yarim { return "kalınan yer" }
            if durum == "bitti" { return "bitti" }
            return nil
        }()
        return Button { ac(part) } label: {
            SadeSatir(no: kendi ? nil : "\(part.no)", ad: part.baslik, sag: sag, vurgulu: yarim, sagVurgulu: yarim,
                      ayirici: ayirici, sonuk: !part.hazir)
        }
        .buttonStyle(.plain).disabled(!part.hazir).accessibilityIdentifier(part.id)
    }
}
