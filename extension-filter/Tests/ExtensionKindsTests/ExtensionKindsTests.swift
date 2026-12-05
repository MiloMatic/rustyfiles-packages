import ExtensionKinds
import XCTest

final class ExtensionKindsTests: XCTestCase {
    func testNoExtensionIsInTwoKinds() {
        var seen: [String: String] = [:]
        for k in kinds + [otherKind] {
            for e in k.extensions {
                XCTAssertEqual(e, e.lowercased(), "\(e) in \(k.id) is not lower case")
                XCTAssertNil(seen[e], "\(e) is in both \(seen[e] ?? "") and \(k.id)")
                seen[e] = k.id
            }
        }
    }

    // 3MF, STEP, F3D and Blender files have types that conform to nothing, SCAD has none
    func testModelsAndCAD() {
        for e in ["stl", "3mf", "glb", "gltf", "obj", "ply", "usdc", "usdz", "step", "stp", "f3d", "scad",
                  "blend", "fcstd", "skp", "sldprt", "iges", "dxf", "dwg", "gcode", "dae", "mtlx", "bbsflmt", "scadtest", "model"] {
            XCTAssertEqual(kind(of: e), "3d", e)
        }
        XCTAssertEqual(kind(of: "STL"), "3d")
        XCTAssertEqual(kind(of: "3mf", uti: "com.trice3d.3mf"), "3d")
    }

    func testCommonKinds() {
        let expected: [String: String] = [
            "png": "image", "jpg": "image", "heic": "image", "svg": "image", "psd": "image", "eps": "image",
            "mp4": "video", "mov": "video", "mp3": "audio", "wav": "audio",
            "pdf": "document", "docx": "document", "xlsx": "spreadsheet", "xlsb": "spreadsheet", "key": "presentation",
            "ts": "code", "js": "code", "py": "code", "sh": "code", "scss": "code",
            "json": "data", "yaml": "data", "xml": "data", "plist": "data", "conf": "data",
            "txt": "text", "md": "text", "html": "web",
            "zip": "archive", "gz": "archive", "tgz": "archive", "dmg": "app", "pkg": "app", "exe": "app",
            "ttf": "font", "otf": "font", "p8": "key",
        ]
        for (e, k) in expected { XCTAssertEqual(kind(of: e), k, e) }
    }

    func testUnknownIsOther() {
        XCTAssertEqual(kind(of: "torrentx"), "other")
        XCTAssertEqual(kind(of: "qqq", uti: "dyn.ah62d4rv4ge80"), "other")
        // macOS would call these an archive and an app
        XCTAssertEqual(kind(of: "bin"), "other")
        XCTAssertEqual(kind(of: "dylib"), "other")
    }

    func testSystemTypeForUnlistedExtension() {
        // not in any list, but macOS knows it is a picture
        XCTAssertEqual(kind(of: "zzz", uti: "public.png"), "image")
    }

    func testOptions() {
        let entries = ["stl", "stl", "stl", "3mf", "3mf", "glb", "png", "html", "zzq", "", ""].map { Entry(ext: $0) }
            + [Entry(ext: "", isDir: true)]
        let made = options(for: entries)
        let ids = made.options.map { $0["id"] as! String }
        XCTAssertEqual(ids, ["group:3d", "ext:html", "ext:png", "ext:zzq", "none", "folders"])
        let children = (made.options[0]["children"] as! [[String: Any]]).map { $0["id"] as! String }
        XCTAssertEqual(children, ["kind:3d", "ext:stl", "ext:3mf", "ext:glb"])
        XCTAssertEqual(made.options[0]["count"] as? Int, 6)
        XCTAssertEqual(extensionsKept(by: ["kind:3d", "ext:stl", "none", "folders"], extensionsOfKind: made.extensionsOfKind),
                       ["stl", "3mf", "glb", "", "/"])
    }

    func testOtherComesLast() {
        let entries = ["a1", "a1", "a1", "a2", "a2", "png"].map { Entry(ext: $0) }
        let ids = options(for: entries).options.map { $0["id"] as! String }
        XCTAssertEqual(ids, ["ext:png", "group:other"])
    }
}
