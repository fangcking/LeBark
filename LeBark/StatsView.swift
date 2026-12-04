import SwiftUI

/// 合并页（原「按周」+「统计」）：本周=自然周，最近30天=滚动窗口。
/// 顶部共享时间控制，下分「名单 / 统计」两个子视图。
/// 全部数据从 store.persons 在内存里聚合，不写盘、不新增持久化字段。
struct StatsView: View {
    @EnvironmentObject private var store: LedgerStore
    @EnvironmentObject private var confirm: CheckConfirm

    enum Period: String, CaseIterable { case week = "本周", month = "最近30天" }
    enum Section: String, CaseIterable { case list = "名单", stats = "统计" }
    enum ListMode: String, CaseIterable { case unchecked = "未结账", checked = "已结账", all = "全部" }
    enum Dimension: String, CaseIterable { case day = "按天", server = "按服务器" }

    @State private var period: Period = .week
    @State private var section: Section = .list
    @State private var listMode: ListMode = .unchecked
    @State private var dimension: Dimension = .day
    @State private var weekMonday = DateUtil.mondayKey(of: PushParser.todayKey())
    @State private var monthEnd = PushParser.todayKey()
    @State private var expandedKey: String? = nil
    @State private var showScreenshot = false
    @State private var toast: String?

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

    // MARK: - 数据（只过滤一次）
    private var scoped: [CheckoutPerson] {
        let s = rangeStart, e = rangeEnd
        return store.persons.filter { $0.dateKey >= s && $0.dateKey <= e }
    }
    private var listShown: [CheckoutPerson] {
        switch listMode {
        case .unchecked: return scoped.filter { !$0.checked }
        case .checked: return scoped.filter { $0.checked }
        case .all: return scoped
        }
    }
    /// 默认按金币降序（统计榜用）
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
    /// 名单视图按天分组（日期倒序，明细按位置/毫秒倒序）
    private func groupedByDay(_ items: [CheckoutPerson]) -> [(key: String, items: [CheckoutPerson])] {
        var buckets: [String: [CheckoutPerson]] = [:]
        for p in items { buckets[p.dateKey, default: []].append(p) }
        return buckets.keys.sorted(by: >).compactMap { k in
            guard let arr = buckets[k] else { return nil }
            let sorted = arr.sorted { a, b in
                if a.position != b.position { return a.position.compare(b.position, options: .numeric) == .orderedDescending }
                if a.timeCode != b.timeCode { return a.timeCode.compare(b.timeCode, options: .numeric) == .orderedDescending }
                return a.name < b.name
            }
            return (k, sorted)
        }
    }
    private static func number(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    var body: some View {
        let source = scoped
        let shown = listShown
        let statRows = makeRows(source)
        let dayGroups = groupedByDay(shown)
        let totalCoins = source.reduce(0) { $0 + $1.coins }
        let totalAmount = source.reduce(0) { $0 + $1.amount }
        let maxCoins = statRows.first?.coins ?? 1
        // 折线图：按天维度用日期正序看趋势
        let chartRows = dimension == .day ? statRows.sorted { $0.key < $1.key } : statRows
        // 每日明细：按时间降序（新的在前）；按服务器维度仍按金币降序
        let detailRows = dimension == .day ? statRows.sorted { $0.key > $1.key } : statRows
        let listAmount = shown.reduce(0) { $0 + $1.amount }
        let uncheckedCount = scoped.filter { !$0.checked }.count

        return NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    // 共享时间控制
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

                    // 子视图切换
                    Picker("视图", selection: $section) {
                        ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if section == .list {
                        Picker("状态", selection: $listMode) {
                            ForEach(ListMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        listSummaryCard(total: scoped.count, unchecked: uncheckedCount, amount: listAmount)

                        if dayGroups.isEmpty {
                            emptyCard(text: "这个范围内没有符合条件的记录")
                        } else {
                            ForEach(dayGroups, id: \.key) { g in dayCard(g) }
                        }
                    } else {
                        statSummaryCard(coins: totalCoins, people: source.count, amount: totalAmount,
                                        count: statRows.count)

                        Picker("维度", selection: $dimension) {
                            ForEach(Dimension.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: dimension) { _ in expandedKey = nil }

                        if statRows.isEmpty {
                            emptyCard(text: "这个范围内没有数据")
                        } else {
                            chartCard(chartRows, maxCoins: maxCoins)
                            detailCard(detailRows)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(Color(hex: "F5F7FC").ignoresSafeArea())
            .navigationTitle("统计")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if section == .list {
                        NavigationLink(isActive: $showScreenshot) {
                            WeekScreenshotView(mondayKey: rangeStart, persons: shown, mode: listMode.rawValue)
                        } label: {
                            Label("截图", systemImage: "camera.viewfinder").foregroundColor(.brandIndigo)
                        }
                        .disabled(shown.isEmpty)
                    }
                }
            }
            .toast($toast)
        }
    }

    // MARK: - 名单视图
    private func listSummaryCard(total: Int, unchecked: Int, amount: Double) -> some View {
        HStack(spacing: 10) {
            VStack(spacing: 4) {
                Text("总名单").font(.system(size: 11)).foregroundColor(.subtle)
                Text("\(total)").font(.system(size: 20, weight: .bold)).foregroundColor(.ink)
            }.frame(maxWidth: .infinity)
            Divider().frame(height: 30)
            VStack(spacing: 4) {
                Text("未结账").font(.system(size: 11)).foregroundColor(.subtle)
                Text("\(unchecked)").font(.system(size: 20, weight: .bold)).foregroundColor(.brandOrange)
            }.frame(maxWidth: .infinity)
            Divider().frame(height: 30)
            VStack(spacing: 4) {
                Text("金额").font(.system(size: 11)).foregroundColor(.subtle)
                Text(String(format: "¥%.1f", amount)).font(.system(size: 18, weight: .bold)).foregroundColor(.brandGreen).monospacedDigit()
            }.frame(maxWidth: .infinity)
        }
        .padding(.vertical, 14)
        .cardStyle()
    }

    private func dayCard(_ group: (key: String, items: [CheckoutPerson])) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(DateUtil.displayCN(group.key), systemImage: "calendar")
                    .font(.system(size: 13.5, weight: .semibold)).foregroundColor(.subtle)
                Spacer()
                Button {
                    let names = group.items.map { $0.name }.joined(separator: "\n")
                    UIPasteboard.general.string = names
                    toast = "已复制 \(DateUtil.displayCN(group.key)) 的 \(group.items.count) 个名字"
                } label: {
                    Label("复制名单", systemImage: "doc.on.doc")
                        .font(.system(size: 12, weight: .medium)).foregroundColor(.brandIndigo)
                }
            }
            ForEach(group.items) { p in
                HStack(spacing: 8) {
                    Text(p.server).font(.system(size: 10.5, weight: .bold)).foregroundColor(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color.brandIndigo.opacity(0.85)).clipShape(Capsule())
                    CopyNameButton(name: p.name)
                    Spacer()
                    Text(String(format: "¥%.2f", p.amount))
                        .font(.system(size: 13, weight: .semibold)).foregroundColor(.brandOrange).monospacedDigit()
                    Button {
                        confirm.request(person: p)
                    } label: {
                        Image(systemName: p.checked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 16)).foregroundColor(p.checked ? .brandGreen : .gray.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 5)
                if p.id != group.items.last?.id { Divider() }
            }
        }
        .cardStyle()
    }

    // MARK: - 统计视图汇总卡
    private func statSummaryCard(coins: Int, people: Int, amount: Double, count: Int) -> some View {
        HStack(spacing: 0) {
            statMetricCell("总金币", Self.number(coins))
            statMetricCell("人次", "\(people)")
            statMetricCell("金额", "¥\(Self.number(Int(amount)))")
            statMetricCell(dimension == .server ? "服务器" : "天数", "\(count)")
        }
        .padding(.vertical, 14)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    private func statMetricCell(_ label: String, _ value: String) -> some View {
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
                lineChart(rows, maxCoins: maxCoins)
                    .frame(height: 150)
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

    /// 折线图：按日期顺序连线，带浅色填充和数据点
    private func lineChart(_ rows: [StatRow], maxCoins: Int) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let padTop: CGFloat = 12
            let padBottom: CGFloat = 24
            let padX: CGFloat = 14
            let chartH = max(1, h - padTop - padBottom)
            let denom = CGFloat(max(maxCoins, 1))
            let stepX = rows.count > 1 ? (w - padX * 2) / CGFloat(rows.count - 1) : 0
            let pts: [CGPoint] = rows.enumerated().map { i, r in
                let x = padX + stepX * CGFloat(i)
                let y = padTop + chartH * (1 - CGFloat(r.coins) / denom)
                return CGPoint(x: x, y: y)
            }

            ZStack {
                // 三条横向网格线
                ForEach([0.0, 0.5, 1.0], id: \.self) { f in
                    Path { p in
                        let y = padTop + chartH * CGFloat(f)
                        p.move(to: CGPoint(x: padX, y: y))
                        p.addLine(to: CGPoint(x: w - padX, y: y))
                    }
                    .stroke(Color(hex: "E8EBF2"), lineWidth: 0.5)
                }

                // 折线下方浅色填充
                if pts.count > 1 {
                    Path { p in
                        p.move(to: CGPoint(x: pts[0].x, y: padTop + chartH))
                        for pt in pts { p.addLine(to: pt) }
                        p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: padTop + chartH))
                        p.closeSubpath()
                    }
                    .fill(Color.brandIndigo.opacity(0.12))

                    // 折线本体
                    Path { p in
                        p.move(to: pts[0])
                        for pt in pts.dropFirst() { p.addLine(to: pt) }
                    }
                    .stroke(Color.brandIndigo, lineWidth: 2)
                }

                // 数据点 + 日期标签
                ForEach(Array(pts.enumerated()), id: \.offset) { i, pt in
                    Circle()
                        .fill(Color.brandIndigo)
                        .frame(width: 6, height: 6)
                        .position(pt)
                    // 点太多时隔几个显示日期，避免挤在一起
                    if rows.count <= 10 || i % 3 == 0 || i == rows.count - 1 {
                        Text(Self.shortDate(rows[i].key))
                            .font(.system(size: 9)).foregroundColor(.subtle)
                            .position(x: pt.x, y: h - 9)
                    }
                }
            }
        }
    }

    // MARK: - 统计明细
    private func detailCard(_ rows: [StatRow]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(dimension == .server ? "服务器明细（金币降序）" : "每日明细（时间降序）")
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

    private func emptyCard(text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.bar").font(.system(size: 30)).foregroundColor(.subtle)
            Text(text).font(.system(size: 14, weight: .medium)).foregroundColor(.ink)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 45).cardStyle()
    }
}

// MARK: - 截图专用视图（干净白底，适合直接截屏发群）

struct WeekScreenshotView: View {
    let mondayKey: String
    let persons: [CheckoutPerson]
    let mode: String
    @State private var copied = false

    private var grouped: [(key: String, items: [CheckoutPerson])] {
        let keys = Array(Set(persons.map { $0.dateKey })).sorted(by: >)
        return keys.map { k in
            (k, persons.filter { $0.dateKey == k }.sorted { a, b in
                if a.position != b.position { return a.position.compare(b.position, options: .numeric) == .orderedDescending }
                if a.timeCode != b.timeCode { return a.timeCode.compare(b.timeCode, options: .numeric) == .orderedDescending }
                return a.name < b.name
            })
        }
    }

    private func copyAll() {
        let text = grouped.map { g in
            "【\(DateUtil.fullCN(g.key))】\n"
                + g.items.map { "\($0.name)  \($0.coins)  ¥\(String(format: "%.2f", $0.amount))" }.joined(separator: "\n")
        }.joined(separator: "\n\n")
        UIPasteboard.general.string = text
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    ForEach(grouped, id: \.key) { g in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(DateUtil.fullCN(g.key))
                                .font(.system(size: 15, weight: .bold)).foregroundColor(.ink)
                            HStack(spacing: 6) {
                                Text("名字").font(.system(size: 10.5)).foregroundColor(.subtle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text("金币").font(.system(size: 10.5)).foregroundColor(.subtle)
                                    .frame(width: 48, alignment: .trailing)
                                Text("需结账").font(.system(size: 10.5)).foregroundColor(.subtle)
                                    .frame(width: 72, alignment: .trailing)
                            }
                            ForEach(g.items) { p in
                                HStack(spacing: 6) {
                                    Text(p.name)
                                        .font(.system(size: 14, weight: .medium)).foregroundColor(.ink)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .lineLimit(1).minimumScaleFactor(0.7)
                                    Text("\(p.coins)")
                                        .font(.system(size: 13)).foregroundColor(.subtle)
                                        .frame(width: 48, alignment: .trailing).monospacedDigit()
                                    Text("¥\(String(format: "%.2f", p.amount))")
                                        .font(.system(size: 13, weight: .semibold)).foregroundColor(.brandOrange)
                                        .frame(width: 72, alignment: .trailing).monospacedDigit()
                                }
                                .padding(.vertical, 2.5)
                            }
                        }
                        .padding(14)
                        .background(Color(hex: "F7F8FC"))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    Button { copyAll() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                            Text(copied ? "已复制" : "复制全部名单")
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.brandIndigo)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Color(hex: "F7F8FC"))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                .padding(20)
            }
            .background(Color.white.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
