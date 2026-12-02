import Foundation

func testUnsupportedStudioDevices() throws {
    let mixedPage = try json(["Controllers": []])
    for model in ["D100N", "D200H"] {
        do {
            let other = try json(["Device": ["Model": model]])
            _ = try UlanziStudioPreset.decode(profileManifest: other, pageManifest: mixedPage, fallbackName: "Other Device")
            try fail("A different controller must never use the D100H coordinate map")
        } catch UlanziStudioPreset.Failure.unsupportedDevice(let unsupported) {
            try expect(unsupported == model, "Report the actual unsupported model")
        }
    }
}

func testInvalidStudioPage() throws {
    let inline = try json(["Device": ["Model": "Dial"], "Controllers": []])
    do {
        _ = try UlanziStudioPreset.decode(profileManifest: inline, pageManifest: Data("[]".utf8), fallbackName: "Invalid Page")
        try fail("Invalid explicit pages must not be replaced by the profile manifest")
    } catch UlanziStudioPreset.Failure.invalidPage {}
}

func testUnsupportedStudioVersion() throws {
    let mixedPage = try json(["Controllers": []])
    do {
        let laterVersion = try json(["Device": ["Model": "Dial"], "Version": "3.0"])
        _ = try UlanziStudioPreset.decode(profileManifest: laterVersion, pageManifest: mixedPage, fallbackName: "New Version")
        try fail("Unknown manifest versions must not be interpreted with the known schema")
    } catch UlanziStudioPreset.Failure.unsupportedVersion {}
}
