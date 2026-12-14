import XCTest
import ShelfCore

final class SubtitlesTests: XCTestCase {
    func testParseWebVTT() {
        let vtt = """
        \u{FEFF}WEBVTT sample

        NOTE ignore this
        00:00.000 --> 00:01.000
        comment

        STYLE
        00:00.000 --> 00:01.000
        ignored

        REGION
        00:00.000 --> 00:01.000
        ignored

        cue-id
        01:02:03.500 --> 01:02:05.000 align:start position:10%
        <v Speaker>Hello <i>world</i></v>
        &amp; &lt;b&gt; &quot;&#39;&nbsp;&amp;lt;

        bad --> 00:10.000
        malformed

        00:60.000 --> 02:00.000
        invalid seconds

        00:05.000 --> 00:04.000
        reversed

        01:02.250 --> 01:03.000
        first
        """.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(Subtitles.parse(vtt), [
            Cue(start: 62.25, end: 63, text: "first"),
            Cue(start: 3723.5, end: 3725, text: "Hello world\n& <b> \"'\u{00A0}&lt;")
        ])
    }

    func testPlainHeaderAndNumericID() {
        XCTAssertEqual(Subtitles.parse("WEBVTT\n\n1\n00:00.000 --> 00:01.000\nHi"),
                       [Cue(start: 0, end: 1, text: "Hi")])
    }

    func testIndexBoundariesAndOverlaps() {
        XCTAssertNil(CueIndex([]).text(at: 0))
        let index = CueIndex([
            Cue(start: 1, end: 8, text: "outer"),
            Cue(start: 2, end: 3, text: "inner"),
            Cue(start: 8, end: 9, text: "next")
        ])
        XCTAssertNil(index.text(at: 0.99))
        XCTAssertEqual(index.text(at: 1), "outer")
        XCTAssertEqual(index.text(at: 2), "inner")
        XCTAssertEqual(index.text(at: 2.99), "inner")
        XCTAssertEqual(index.text(at: 3), "outer")
        XCTAssertEqual(index.text(at: 8), "next")
        XCTAssertNil(index.text(at: 9))
    }
}
