import Foundation

/// Sıcaklığa göre fan kademesini kendiliğinden seçen kural.
/// Eşikler arasında bir "ara bant" var: kademe ancak alt sınırın altına
/// inilince düşer, böylece fan sürekli inip çıkmaz (histerezis).
enum FanRule: String, CaseIterable {
    case off
    case cool
    case balanced
    case quiet

    var title: String {
        switch self {
        case .off: return "Kapalı (elle seç)"
        case .cool: return "Serin"
        case .balanced: return "Dengeli"
        case .quiet: return "Sessiz"
        }
    }

    /// full: bu sıcaklığın üstünde tam güç · medium: üstünde orta
    /// release: bunun altına inince sistem otomatiğine bırak
    var thresholds: (full: Double, medium: Double, release: Double)? {
        switch self {
        case .off: return nil
        case .cool: return (full: 85, medium: 70, release: 60)
        case .balanced: return (full: 90, medium: 80, release: 70)
        case .quiet: return (full: 95, medium: 88, release: 80)
        }
    }

    var detail: String? {
        guard let t = thresholds else { return nil }
        return "\(Int(t.medium))° orta · \(Int(t.full))° tam · \(Int(t.release))° altı otomatik"
    }

    /// Verilen sıcaklıkta olunması gereken kademe. Ara bantta mevcut kademe korunur.
    func mode(at temperature: Double, current: FanMode) -> FanMode {
        guard let t = thresholds else { return current }
        if temperature >= t.full { return .full }
        if temperature >= t.medium { return .medium }
        if temperature < t.release { return .auto }
        return current
    }
}
