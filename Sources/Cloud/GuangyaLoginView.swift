// Adapted from DVProbe (MIT). See Resources/Licenses/DVProbe-Guangya.txt.

import CoreImage.CIFilterBuiltins
import NoctiaCore
import SwiftUI
import UIKit
import WebKit

@MainActor
struct GuangyaLoginView: View {
    @ObservedObject var model: FileSourcesModel
    @State private var showsWebPage = false

    var body: some View {
        NavigationStack {
            Group {
                switch model.authorization {
                case .preparing:
                    ProgressView("正在申请授权二维码…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .waiting(let device, let progress):
                    authorizationContent(device, progress: progress)
                case .failure(let message):
                    ContentUnavailableView {
                        Label("光鸭授权失败", systemImage: "exclamationmark.circle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("重新申请") {
                            showsWebPage = false
                            model.startLogin()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("光鸭官方授权")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: model.cancelLogin)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if case .waiting(let device, _) = model.authorization, showsWebPage {
                        Menu {
                            Button("显示二维码", systemImage: "qrcode") { showsWebPage = false }
                            Link(destination: device.verificationURL) {
                                Label("在浏览器中打开", systemImage: "safari")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .accessibilityLabel("授权选项")
                        }
                    }
                }
            }
        }
    }

    private func authorizationContent(_ device: DeviceAuthorization, progress: LoginProgress?) -> some View {
        VStack(spacing: 16) {
            Text(progress?.message ?? "等待光鸭确认授权")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.top, 12)
                .padding(.horizontal, 18)

            if showsWebPage {
                GuangyaOfficialPage(url: device.verificationURL)
                    .id(device.verificationURL)
            } else {
                ScrollView {
                    VStack(spacing: 18) {
                        GuangyaQRCode(url: device.verificationURL)
                        Text("使用另一台设备扫描二维码")
                            .font(.subheadline)
                        Button("在这台 iPhone 上授权") { showsWebPage = true }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(16)
                }
            }
        }
    }
}

@MainActor
private struct GuangyaQRCode: View {
    let url: URL
    @State private var image: UIImage?
    private static let context = CIContext()

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .accessibilityLabel("光鸭授权二维码")
            } else {
                ProgressView()
            }
        }
        .frame(width: 174, height: 174)
        .padding(12)
        .background(.white, in: RoundedRectangle(cornerRadius: 12))
        .task(id: url) {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(url.absoluteString.utf8)
            guard let generated = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)),
                  let cgImage = Self.context.createCGImage(generated, from: generated.extent) else { return }
            image = UIImage(cgImage: cgImage)
        }
    }
}

private struct GuangyaOfficialPage: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: ()) {
        view.stopLoading()
    }
}
