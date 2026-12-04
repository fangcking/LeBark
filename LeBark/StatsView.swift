import SwiftUI

/// 统计页：按自然周 / 最近30天，分别按服务器、按天汇总金币与金额。
/// 全部数据从 store.persons 在内存里聚合，不写盘、不新增持久化字段。
struct StatsView: View {
    @EnvironmentObject private var store: LedgerStore

    enum Period: String, CaseIterable { case week = "本周", month = "最近30天" }
    enum Dimension: String, CaseIterable { case server = "按服务器", day = "按天" }

    @State private var period: Period = .week
    @State private var dimension: Dimension = .server
    // 本周锚点：所在周的周一；最近30天锚点：窗口结束日
    @State private var weekMonday = DateUtil.mondayKey(of: PushParser.todayKey())
    @State private var monthEnd = PushParser.todayKey()
    @State private var expandedKey: String? = nil

    private struct StatRow: Identifiable {
        let key: String
        let label: String
        let coins: Int
        let people: Int
        let amount: Double
        let items: [CheckoutPerson]
        var id: String { key }
    }

    // MARK: - 时间范围（本周=自然周；最近30天=滚动窗口）
    private var rangeStart: String {
        if period == .week { return weekMonday }
        return DateUtil.dateKey(monthEnd, addingDays: -29)
    }
    private var rangeEnd: String {
        if period == .week { return DateUtil.dateKey(weekMonday, addingDays: 6) }
        return monthEnd
    }
    private var rangeLabel: String {
        Self.shortDate(rangeStart) + " ~ " + Self.shortDate(rangeEnd)
    }
    private static func shortDate(_ key: String) -> String {
        let p = key.split(separator: "-")
        return p.count >= 3 ? "\(p[p.count - 2])/\(p[p.count - 1])" : key
    }
    private func shift(_ delta: Int) {
        if period == .week {
            weekMonday = DateUtil.dateKey(weekMonday, addingDays: 7 * delta)
        } else {
            monthEnd = DateUtil.dateKey(monthEnd, addingDays: 30 * delta)
        }
        expandedKey = nil
    }

    // MARK: - 聚合（只过滤一次、分组一次）
    private var scoped: [CheckoutPerson] {
        let s = rangeStart, e = rangeEnd
        return store.persons.filter { $0.dateKey >= s && $0.dateKey <= e }
    }
    private func makeRows(_ source: [CheckoutPerson]) -> [StatRow] {
        var buckets: [String: [CheckoutPerson]] = [:]
        for p in source {
            let k = (dimension == .server) ? p.server : p.dateKey
            buckets[k, default: []].append(p)
        }
        var result: [StatRow] = []
        for (k, items) in buckets {
            result.append(StatRow(
                key: k,
                label: (dimension == .server) ? k : DateUtil.displayCN(k),
                coins: items.reduce(0) { $0 + $1.coins },
                people: items.count,
                amount: items.reduce(0) { $0 + $1.amount },
                items: items
            ))
        }
        return result.sorted { $0.coins > $1.coins }
    }
    private static func number(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    var body: some View {
        // 一次算好，下面全部复用；避免 body 内多处重复过滤几千条。
        let source = scoped
        let statRows = makeRows(source)
        let totalCoins = source.reduce(0) { $0 + $1.coins }
        let totalAmount = source.reduce(0) { $0 + $1.amount }
        let maxCoins = statRows.first?.coins ?? 1
        // 按天：图表按日期正序看趋势；明细仍按金币降序
        let chartRows = dimension == .day ? statRows.sorted { $0.key < $1.key } : statRows

        return NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("范围", selection: $period) {
                        ForEach(Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Button { shift(-1) } label: {
                            Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundColor(.brandIndigo)
                        }
                        Spacer()
                        Text(rangeLabel).font(.system(size: 14, weight: .bold)).foregroundColor(.ink)
                        Spacer()
                        Button { shift(1) } label: {
                            Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).foregroundColor(.brandIndigo)
                        }
                    }
                    .padding(.horizontal, 6)

                    summaryCard(coins: totalCoins, people: source.count, amount: totalAmount,
                                count: dimension == .server ? statRows.count : statRows.count)

                    Picker("维度", selection: $dimension) {
                        ForEach(Dimension.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: dimension) { _ in expandedKey = nil }

                    if statRows.isEmpty {
                        emptyCard
                    } else {
                        chartCard(chartRows, maxCoins: maxCoins)
                        detailCard(statRows)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(Color(hex: "F5F7FC").ignoresSafeArea())
            .navigationTitle("统计")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - 汇总卡片
    private func summaryCard(coins: Int, people: Int, amount: Double, count: Int) -> some View {
        HStack(spacing: 0) {
            metricCell("总金币", Self.number(coins))
            metricCell("人次", "\(people)")
            metricCell("金额", "¥\(Self.number(Int(amount)))")
            metricCell(dimension == .server ? "服务器" : "天数", "\(count)")
        }
        .padding(.vertical, 14)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    private func metricCell(_ label: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 14, weight: .bold)).foregroundColor(.brandIndigo)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.system(size: 11)).foregroundColor(.subtle)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 图表卡片
    private func chartCard(_ rows: [StatRow], maxCoins: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(dimension == .server ? "各服务器金币（降序）" : "每日金币趋势")
                .font(.system(size: 13, weight: .semibold)).foregroundColor(.ink)

            if dimension == .server {
                VStack(spacing: 11) {
                    ForEach(rows) { r in serverBar(r, maxCoins: maxCoins) }
                }
            } else {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(rows) { r in dayBar(r, maxCoins: maxCoins) }
                }
                .frame(height: 118)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func serverBar(_ r: StatRow, maxCoins: Int) -> some View {
        HStack(spacing: 10) {
            Text(r.label)
                .font(.system(size: 12, weight: .medium)).foregroundColor(.ink)
                .frame(width: 42, alignment: .leading).lineLimit(1)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(hex: "EEF1F7"))
                    Capsule().fill(Color.brandIndigo)
                        .frame(width: max(4, geo.size.width * CGFloat(r.coins) / CGFloat(max(maxCoins, 1))))
                }
            }
            .frame(height: 10)
            Text(Self.number(r.coins))
                .font(.system(size: 12, weight: .semibold)).foregroundColor(.brandOrange)
                .monospacedDigit().frame(width: 56, alignment: .trailing)
        }
    }

    private func dayBar(_ r: StatRow, maxCoins: Int) -> some View {
        VStack(spacing: 4) {
            Spacer(minLength: 0)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color.brandIndigo)
                .frame(height: max(3, 88 * CGFloat(r.coins) / CGFloat(max(maxCoins, 1))))
            Text(Self.shortDate(r.key))
                .font(.system(size: 9)).foregroundColor(.subtle).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 明细卡片（金币降序，点开展开人名）
    private func detailCard(_ rows: [StatRow]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(dimension == .server ? "服务器明细（金币降序）" : "每日明细（金币降序）")
                .font(.system(size: 13, weight: .semibold)).foregroundColor(.ink)
                .padding(.bottom, 6)

            ForEach(rows) { r in
                VStack(spacing: 0) {
                    Button {
                        expandedKey = (expandedKey == r.key) ? nil : r.key
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: expandedKey == r.key ? "chevron.down" : "chevron.right")
                                .font(.system(size: 10)).foregroundColor(.subtle)
                            Text(r.label)
                                .font(.system(size: 13, weight: .medium)).foregroundColor(.ink)
                                .lineLimit(1)
                            Spacer()
                            Text("\(r.people)人次")
                                .font(.system(size: 11)).foregroundColor(.subtle)
                            Text(Self.number(r.coins))
                                .font(.system(size: 13, weight: .semibold)).foregroundColor(.brandIndigo)
                                .monospacedDigit()
                            Text(String(format: "¥%.2f", r.amount))
                                .font(.system(size: 12, weight: .medium)).foregroundColor(.brandOrange)
                                .monospacedDigit()
                        }
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)

                    if expandedKey == r.key {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(r.items.sorted { a, b in
                                if a.position != b.position { return a.position.compare(b.position, options: .numeric) == .orderedAscending }
                                return a.name < b.name
                            }) { p in
                                HStack(spacing: 8) {
                                    CopyNameButton(name: p.name)
                                    Spacer()
                                    Text("金 \(p.coins)").font(.system(size: 11)).foregroundColor(.subtle)
                                    Text(String(format: "¥%.2f", p.amount))
                                        .font(.system(size: 11, weight: .medium)).foregroundColor(.brandOrange)
                                }
                            }
                        }
                        .padding(.leading, 20)
                        .padding(.bottom, 10)
                    }
                }
                Divider()
            }
        }
        .padding(14)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var emptyCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.bar").font(.system(size: 34)).foregroundColor(.subtle)
            Text("这个范围内没有数据").font(.system(size: 14, weight: .medium)).foregroundColor(.ink)
            Text("试试切换时间范围").font(.system(size: 12)).foregroundColor(.subtle)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
