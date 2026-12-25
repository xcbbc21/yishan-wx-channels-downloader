import AppKit
import Foundation
import WebKit

// Renders the Yishan Lab Kingfisher SVG into:
// 1. AppIcon_1024.png (macOS squircle inset ~82.4% with subtle drop shadow on transparent 1024x1024 canvas)
// 2. AppIcon_256.png (in-app header icon)
// 3. MenuBarIcon_36.png & MenuBarIcon_18.png (solid black template silhouette for macOS menu bar)

guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: swift generate_icons.swift <svg_path> <out_dir>\n", stderr)
    exit(1)
}

let svgPath = CommandLine.arguments[1]
let outDir = CommandLine.arguments[2]

let svgURL = URL(fileURLWithPath: svgPath)
let outDirURL = URL(fileURLWithPath: outDir, isDirectory: true)
let rawSVG = try String(contentsOf: svgURL, encoding: .utf8)

// Extract inner <g ...>...</g> for monochrome menu bar silhouette
let silhouetteSVG: String = {
    if let rangeStart = rawSVG.range(of: "<g "),
       let rangeEnd = rawSVG.range(of: "</g>", options: .backwards) {
        let gBlock = String(rawSVG[rangeStart.lowerBound..<rangeEnd.upperBound])
            .replacingOccurrences(of: "fill=\"url\\([^\\\"]+\\)\"", with: "fill=\"#000000\"", options: .regularExpression)
        // Crop tightly around the kingfisher silhouette for a crisp 18pt/36px menu bar icon
        return """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="32 32 192 192" width="256" height="256">
          <g transform="translate(-8 -6) scale(1.03)">
          \(gBlock)
          </g>
        </svg>
        """
    }
    return rawSVG
}()

final class SVGIconRenderer: NSObject, WKNavigationDelegate {
    private var webView: WKWebView!
    private var currentSize: Int = 0
    private var completion: ((NSImage?) -> Void)?

    func render(svg: String, size: Int, insetRatio: CGFloat = 1.0, shadow: Bool = false, completion: @escaping (NSImage?) -> Void) {
        self.currentSize = size
        self.completion = completion

        let html = """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
          html, body {
            margin: 0;
            padding: 0;
            width: \(size)px;
            height: \(size)px;
            background: transparent;
            overflow: hidden;
            display: flex;
            align-items: center;
            justify-content: center;
          }
          .wrap {
            width: \(Int((CGFloat(size) * insetRatio).rounded()))px;
            height: \(Int((CGFloat(size) * insetRatio).rounded()))px;
            display: flex;
            align-items: center;
            justify-content: center;
            \(shadow ? "filter: drop-shadow(0 \(max(1, size / 70))px \(max(2, size / 44))px rgba(0,0,0,0.28));" : "")
          }
          svg {
            width: 100%;
            height: 100%;
            display: block;
          }
        </style>
        </head>
        <body><div class="wrap">\(svg)</div></body>
        </html>
        """

        let config = WKWebViewConfiguration()
        let frame = NSRect(x: 0, y: 0, width: size, height: size)
        webView = WKWebView(frame: frame, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = self
        webView.loadHTMLString(html, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Wait briefly for compositor to finish vector rasterization
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self = self else { return }
            let snapConfig = WKSnapshotConfiguration()
            snapConfig.rect = CGRect(x: 0, y: 0, width: self.currentSize, height: self.currentSize)
            snapConfig.snapshotWidth = NSNumber(value: self.currentSize)
            if #available(macOS 10.15, *) {
                // Keep exact logical pixel mapping
            }
            webView.takeSnapshot(with: snapConfig) { image, error in
                if let error = error {
                    fputs("Snapshot error: \(error)\n", stderr)
                }
                self.completion?(image)
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fputs("Navigation error: \(error)\n", stderr)
        completion?(nil)
    }
}

func savePNG(_ image: NSImage, width: Int, height: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "IconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }
    rep.size = NSSize(width: width, height: height)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    NSColor.clear.set()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    image.draw(
        in: NSRect(x: 0, y: 0, width: width, height: height),
        from: .zero,
        operation: .sourceOver,
        fraction: 1.0
    )
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try pngData.write(to: url)
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

let renderer = SVGIconRenderer()

struct Job {
    let svg: String
    let size: Int
    let inset: CGFloat
    let shadow: Bool
    let filename: String
}

let jobs: [Job] = [
    Job(svg: rawSVG, size: 1024, inset: 0.824, shadow: true, filename: "AppIcon_1024.png"),
    Job(svg: rawSVG, size: 256, inset: 0.92, shadow: false, filename: "AppIcon_256.png"),
    Job(svg: silhouetteSVG, size: 36, inset: 0.92, shadow: false, filename: "MenuBarIcon@2x.png"),
    Job(svg: silhouetteSVG, size: 18, inset: 0.92, shadow: false, filename: "MenuBarIcon.png"),
]

func runNext(_ index: Int) {
    guard index < jobs.count else {
        print("All icon renders complete.")
        exit(0)
    }
    let job = jobs[index]
    renderer.render(svg: job.svg, size: job.size, insetRatio: job.inset, shadow: job.shadow) { img in
        guard let img = img else {
            fputs("Failed to render \(job.filename)\n", stderr)
            exit(2)
        }
        let dest = outDirURL.appendingPathComponent(job.filename)
        do {
            try savePNG(img, width: job.size, height: job.size, to: dest)
            print("Saved \(job.filename) (\(job.size)x\(job.size))")
            runNext(index + 1)
        } catch {
            fputs("Save failed for \(job.filename): \(error)\n", stderr)
            exit(3)
        }
    }
}

runNext(0)
app.run()
