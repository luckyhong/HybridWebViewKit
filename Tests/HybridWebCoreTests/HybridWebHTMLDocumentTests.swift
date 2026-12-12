import HybridWebCore
import XCTest

final class HybridWebHTMLDocumentTests: XCTestCase {
    func testRendersEscapedTitleNonceAndBody() {
        let document = HybridWebHTMLDocument(
            title: "<Terms> & \"Privacy\"",
            bodyHTML: "<p>Body</p>",
            styleSheets: ["img{max-width:100%}"],
            scripts: ["console.log(1)"],
            language: "zh-Hans"
        )
        let html = document.render(nonce: "N0nce")
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html>"))
        XCTAssertTrue(html.contains(#"<html lang="zh-Hans">"#))
        XCTAssertTrue(html.contains("<title>&lt;Terms&gt; &amp; \"Privacy\"</title>"))
        XCTAssertTrue(html.contains(#"<style nonce="N0nce">img{max-width:100%}</style>"#))
        XCTAssertTrue(html.contains(#"<script nonce="N0nce">console.log(1)</script>"#))
        XCTAssertTrue(html.contains("<p>Body</p>"))
        XCTAssertTrue(html.contains("script-src &#39;nonce-N0nce&#39;"))
    }

    func testDefaultPolicyBlocksScriptsFramesAndForms() {
        let header = HybridWebContentSecurityPolicy().header(nonce: "n", hasScripts: false)
        XCTAssertTrue(header.contains("default-src 'none'"))
        XCTAssertTrue(header.contains("script-src 'none'"))
        XCTAssertTrue(header.contains("frame-src 'none'"))
        XCTAssertTrue(header.contains("form-action 'none'"))
        XCTAssertTrue(header.contains("style-src 'unsafe-inline'"))
        XCTAssertTrue(header.contains("img-src https: http: data: blob:"))
    }

    func testStrictPolicyVariants() {
        let policy = HybridWebContentSecurityPolicy(
            allowsRemoteImages: false,
            allowsInlineStyles: false,
            allowsSecureFrames: true,
            additionalDirectives: ["connect-src https://api.example.com"]
        )
        let header = policy.header(nonce: "n", hasScripts: true)
        XCTAssertTrue(header.contains("img-src data: blob:"))
        XCTAssertTrue(header.contains("style-src 'nonce-n'"))
        XCTAssertTrue(header.contains("script-src 'nonce-n'"))
        XCTAssertTrue(header.contains("frame-src https:"))
        XCTAssertTrue(header.hasSuffix("connect-src https://api.example.com"))
    }

    func testNoncesAreRandomAndLongEnough() {
        let first = HybridWebHTMLDocument.makeNonce()
        let second = HybridWebHTMLDocument.makeNonce()
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(Data(base64Encoded: first)?.count, 16)
    }

    func testViewport() {
        XCTAssertTrue(HybridWebHTMLDocument(bodyHTML: "").render(nonce: "n").contains("user-scalable=no"))
        let zoomable = HybridWebHTMLDocument(bodyHTML: "", viewport: .deviceWidth(allowsZoom: true)).render(nonce: "n")
        XCTAssertTrue(zoomable.contains(#"content="width=device-width, initial-scale=1""#))
    }
}
