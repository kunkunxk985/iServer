import AppKit
import SwiftUI

struct ClientSubscriptionView: View {
    @Environment(AppModel.self) private var model
    let client: Client
    @State private var link: LinkState = .loading
    @State private var linkFormat: SubscriptionLink.Format = .standard
    @State private var linkCopied = CopyFeedback()
    @State private var qrCopied = CopyFeedback()

    private enum LinkState: Equatable {
        case loading
        case ready([SubscriptionLink])
        case unavailable(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Text("订阅").font(Theme.heading)
                if case .ready = link {
                    Text("⌘C 快速复制")
                        .font(Theme.label)
                        .foregroundStyle(Theme.tertiaryText)
                }
                Spacer()
                if case .ready(let links) = link, links.count > 1 {
                    Picker("订阅格式", selection: $linkFormat) {
                        ForEach(links.map(\.format), id: \.self) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }

            switch link {
            case .loading:
                SubscriptionLinkSkeleton()
            case .unavailable(let reason):
                Text(reason)
                    .font(Theme.ui(12.5))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            case .ready(let links):
                let current = links.first { $0.format == linkFormat } ?? links[0]
                let url = current.url
                HStack(alignment: .center, spacing: 14) {
                    QRCodeView(text: url)
                        .frame(width: 96, height: 96)
                    VStack(alignment: .leading, spacing: 9) {
                        Text(current.format.hint)
                            .font(Theme.ui(12))
                            .foregroundStyle(Theme.secondaryText)
                        Text(url)
                            .font(.system(size: 11.5, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button(
                                linkCopied.isVisible ? "已复制链接" : "复制链接",
                                systemImage: linkCopied.isVisible ? "checkmark" : "doc.on.doc"
                            ) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(url, forType: .string)
                                linkCopied.show()
                                model.showToast("已复制「\(client.name)」的订阅链接")
                            }

                            Button(
                                qrCopied.isVisible ? "已复制图片" : "复制二维码",
                                systemImage: qrCopied.isVisible ? "checkmark" : "qrcode"
                            ) {
                                if let qrImage = QRCodeView.exportImage(for: url) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.writeObjects([qrImage])
                                    qrCopied.show()
                                    model.showToast("已复制二维码图片，可直接粘贴发送")
                                }
                            }
                            .help("复制高清二维码图片到剪贴板，可直接粘贴到聊天软件")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
                .insetSurface()
                .onChange(of: linkFormat) {
                    linkCopied.clear()
                    qrCopied.clear()
                }
            }
        }
        .task(id: "\(client.id)|\(client.subId ?? "")") {
            linkCopied.clear()
            qrCopied.clear()
            link = .loading
            await loadLink(client)
        }
        .onChange(of: model.subscriptionCopyCount) { _, _ in
            linkCopied.show()
        }
        .onChange(of: linkFormat, initial: true) { _, format in
            model.inspectedLinkFormat = format
        }
        .onDisappear { model.inspectedLinkFormat = .standard }
    }

    private func loadLink(_ client: Client) async {
        guard client.subId?.isEmpty == false else {
            link = .unavailable("这个客户端没有订阅 ID，面板里为它生成一个后才会有订阅链接。")
            return
        }
        do {
            let links = try await model.subscriptionLinks(for: client)
            guard !Task.isCancelled else { return }
            if !links.isEmpty {
                if !links.contains(where: { $0.format == linkFormat }) { linkFormat = links[0].format }
                link = .ready(links)
            } else {
                link = .unavailable("面板没有开启订阅服务。在 3X-UI 的「面板设置 → 订阅」里启用后即可在这里取得链接。")
            }
        } catch {
            guard !Task.isCancelled else { return }
            link = .unavailable("读取订阅设置失败：\(XUIError.safeMessage(error))")
        }
    }
}

private extension SubscriptionLink.Format {
    var title: String {
        switch self {
        case .standard: "通用"
        case .clash: "Clash"
        }
    }

    var hint: String {
        switch self {
        case .standard: "小火箭、v2rayN 等客户端直接导入"
        case .clash: "Clash Verge、Mihomo 等客户端直接导入"
        }
    }
}
