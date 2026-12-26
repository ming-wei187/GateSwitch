import SwiftUI

struct ProfilePicker: View {
    @EnvironmentObject var model: GatewayModel

    var body: some View {
        Picker("网络方案", selection: Binding(get: { model.selectedID }, set: model.chooseProfile)) {
            ForEach(model.profiles) { item in
                Text(item.name.isEmpty ? "未命名" : item.name).tag(item.id)
            }
        }
        .labelsHidden()
        .controlSize(.small)
        .disabled(model.changingNetwork)
        .help("选择方案不会立即修改网络")
    }
}

struct GatewayTiles: View {
    @EnvironmentObject var model: GatewayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            tile(model.onName, address: model.onGateway, color: .blue)
            tile(model.offName, address: model.offGateway, color: .teal)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.currentRouter)
    }

    private func tile(_ name: String, address: String, color: Color) -> some View {
        let active = !address.isEmpty && model.currentRouter == address
        let value = model.readings[address]
        let available = value?.hasSuffix(" ms") == true
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Circle().fill(value == nil ? Color.secondary : available ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)
                Text(name).font(.caption.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if active {
                    Text("当前").font(.system(size: 9, weight: .semibold)).foregroundStyle(color)
                }
            }
            Text(value ?? (address.isEmpty ? "待设置" : "—"))
                .font(.system(size: 16, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(active ? color : Color.primary)
            Text(address.isEmpty ? "未配置网关" : address)
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 12).fill(active ? color.opacity(0.10) : Color.secondary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(active ? color.opacity(0.38) : Color.secondary.opacity(0.12)))
        .accessibilityElement(children: .combine)
    }
}

struct ProfileEditor: View {
    @EnvironmentObject var model: GatewayModel
    @State private var confirmingDelete = false

    var body: some View {
        HStack {
            ProfilePicker()
            Spacer()
            Button("新增") { model.createProfile() }.disabled(model.profiles.count >= 32)
            Button(role: .destructive) { confirmingDelete = true } label: { Image(systemName: "trash") }
                .help("删除当前方案").disabled(model.profiles.count < 2)
                .alert("删除“\(model.profileName)”？", isPresented: $confirmingDelete) {
                    Button("取消", role: .cancel) {}
                    Button("删除", role: .destructive) { model.deleteProfile() }
                } message: { Text("只删除本地方案，不修改系统网络设置。") }
        }
        HStack {
            Text("名称").font(.caption)
            TextField("家里、公司、工作室…", text: $model.profileName)
                .textFieldStyle(.roundedBorder)
                .onChange(of: model.profileName) { _ in model.persist() }
        }
        HStack {
            Button("导入 JSON") { model.transferProfiles(importing: true) }
            Button("导出全部") { model.transferProfiles(importing: false) }
        }.controlSize(.small)
        Text("选择方案仅加载设置。切换一次网关后，此方案开始管理网络。")
            .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct RecoveryControls: View {
    @EnvironmentObject var model: GatewayModel
    @State private var confirming = false

    var body: some View {
        Toggle("自动回退至\(model.offName)", isOn: Binding(get: { model.failoverEnabled }, set: model.updateFailover))
        Text("连续 3 次 ping 不通\(model.onName)，且\(model.offName)可达时回退。若设备禁用 ping，请勿开启。")
            .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Divider()
        Button { confirming = true } label: { Label("恢复 DHCP 与自动 DNS", systemImage: "arrow.counterclockwise") }
            .alert("恢复 \(model.service) 的自动网络配置？", isPresented: $confirming) {
                Button("取消", role: .cancel) {}
                Button("确认恢复", role: .destructive) { model.restoreManually() }
            } message: {
                Text("将清除手动 IP、网关和自定义 DNS，可能短暂断网。已保存的方案不会删除。")
            }
    }
}
