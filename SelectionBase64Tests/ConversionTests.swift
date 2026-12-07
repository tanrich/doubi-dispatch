import XCTest
@testable import SelectionBase64

final class ConversionTests: XCTestCase {
    func testEncodesTrimmedURL() {
        let conversion = Conversion(selection: " \nhttps://example.org/feishu\t ")

        XCTAssertEqual(conversion, .encode("https://example.org/feishu"))
        XCTAssertEqual(conversion?.result, "aHR0cHM6Ly9leGFtcGxlLm9yZy9mZWlzaHU=")
        XCTAssertEqual(conversion?.title, "转 Base64")
    }

    func testDecodesUTF8TextAndPreservesItsWhitespace() {
        let conversion = Conversion(selection: " \nIOS9oOWlvQo=\t ")

        XCTAssertEqual(conversion, .decode(" 你好\n"))
        XCTAssertEqual(conversion?.result, " 你好\n")
        XCTAssertEqual(conversion?.title, "解 Base64")
        XCTAssertEqual(Conversion(selection: "YWJj"), .decode("abc"))
        XCTAssertEqual(Conversion(selection: "IA=="), .decode(" "))
        XCTAssertEqual(Conversion(selection: "Pz8/"), .decode("???"))
        XCTAssertEqual(Conversion(selection: "Pj4+"), .decode(">>>"))
    }

    func testDecodesEncodedURL() throws {
        let url = "https://example.org/feishu"
        let encoded = try XCTUnwrap(Conversion(selection: url)?.result)

        XCTAssertEqual(Conversion(selection: encoded), .decode(url))
    }

    func testFindsFeishuOrLarkofficeInAnyPartOfTheOriginalURLIgnoringCase() {
        let urls = [
            "http://FeIsHu.example.org",
            "HTTPS://example.org/FEISHU",
            "https://example.org/?Feishu=value",
            "https://example.org/?source=fEiShU",
            "https://example.org/#fEiShU",
            "https://FEISHU@example.org",
            "https://user:FEISHU@example.org",
            "https://[::1]:8443/FEISHU",
            "https://[fe80::1%25en0]/FEISHU",
            "https://[v1.feishu]/",
            "https://example.org/FEISHU%20link",
            "https://LarkOffice.example.org",
            "https://example.org/wiki/LARKOFFICE",
            "https://example.org/?source=lArKoFfIcE",
            "https://example.org/#larkoffice",
            "https://user:larkoffice@example.org",
            "https://[::1]:8443/larkoffice"
        ]
        for url in urls {
            XCTAssertEqual(Conversion(selection: url), .encode(url), url)
        }
    }

    func testEncodesLarkofficeURL() {
        let url = "https://example.org/larkoffice/wiki/abc"
        let conversion = Conversion(selection: url)

        XCTAssertEqual(conversion, .encode(url))
        XCTAssertEqual(conversion?.result, Data(url.utf8).base64EncodedString())
        XCTAssertEqual(conversion?.title, "转 Base64")
    }

    func testRejectsPlainTextAndInvalidURLs() {
        let selections = [
            "ordinary text",
            "feishu",
            "feishu.example.org",
            "//feishu.example.org",
            "https://example.org",
            "https://example.org/%66eishu",
            "https://example.org/%6carkoffice",
            "ftp://feishu.example.org",
            "https:feishu.example.org",
            "https:///feishu",
            "https://feishu.example.org/white space",
            "https://feishu.example.org/%not-an-escape",
            "https://feishu.example.org\nhttps://example.org",
            "https://feishu.example.org:abc/",
            "https://feishu.example.org:65536/",
            "https://feishu.example.org:999999999999999999999/",
            "https://[feishu]/",
            "https://%2F/feishu"
        ]
        for selection in selections {
            XCTAssertNil(Conversion(selection: selection), selection)
        }
    }

    func testRejectsInvalidAndNonCanonicalBase64() {
        let selections = [
            "Zg", "Zg=", "Zg===", "Z=g=", "Zg==Zg==", "Zh==",
            "Z g==", "Zg\n==", "Pz8_", "Pz8-"
        ]

        for selection in selections {
            XCTAssertNil(Conversion(selection: selection), selection)
        }
    }

    func testRejectsNonUTF8AndEmptySelection() {
        XCTAssertNil(Conversion(selection: "/w=="))
        XCTAssertNil(Conversion(selection: ""))
        XCTAssertNil(Conversion(selection: " \t\n\u{00A0}"))
    }

    func testLiteralLinkRequiresExactURLWithoutControlCharacters() {
        let url = "https://example.test/feishu"
        XCTAssertTrue(Conversion.isHTTPURL(url))
        XCTAssertFalse(Conversion.isHTTPURL(url + "\n"))
        XCTAssertFalse(Conversion.isHTTPURL(url + "\t"))
        XCTAssertFalse(Conversion.isHTTPURL(url + "\u{2028}"))
    }
}
