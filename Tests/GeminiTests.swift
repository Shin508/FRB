import XCTest
@testable import FRB

final class GeminiTests:XCTestCase {
    let prefs = UserDefaults.standard
    let slots = [KeySlot(name:"A"),KeySlot(name:"B")]
    var before:[String:Any] = [:]
    override func setUp() {
        super.setUp()
        for key in ["aiConsent","attempts","preferredModel","aiServer"] { before[key] = prefs.object(forKey:key) }
        prefs.set(false,forKey:"aiServer")
        prefs.set(true,forKey:"aiConsent"); prefs.set(4,forKey:"attempts"); prefs.set("",forKey:"preferredModel")
    }
    override func tearDown() {
        for key in ["aiConsent","attempts","preferredModel","aiServer"] {
            if let value = before[key] { prefs.set(value,forKey:key) } else { prefs.removeObject(forKey:key) }
        }
        slots.forEach { prefs.removeObject(forKey:"status." + $0.id) }
        super.tearDown()
    }
    var discover:Data {
        Data(#"{"models":[{"name":"models/gemini-flash-test","supportedGenerationMethods":["generateContent"]},{"name":"models/gemini-pro-test","supportedGenerationMethods":["generateContent"]},{"name":"models/gemini-embedding-test","supportedGenerationMethods":["embedContent"]}]}"#.utf8)
    }
    var answer:Data {
        Data(#"{"candidates":[{"content":{"parts":[{"text":"Risposta verificata"}]},"finishReason":"STOP"}]}"#.utf8)
    }
    func testRotatesFromUnavailableKey() async throws {
        var tried:[String] = []
        let provider = Gemini(send:{ req in
            if req.httpMethod != "POST" { return self.discover }
            let key = req.value(forHTTPHeaderField:"x-goog-api-key") ?? ""
            tried.append(key)
            if tried.count == 1 { throw HTTP.Status(code:429) }
            return self.answer
        },activeSlots:{ self.slots },lookup:{ $0 })
        let text = try await provider.generate("Domanda")
        XCTAssertEqual(text,"Risposta verificata")
        XCTAssertEqual(tried,slots.map(\.id))
    }
    func testSelectsDifferentModelAfterFailure() async throws {
        var paths:[String] = []
        let provider = Gemini(send:{ req in
            if req.httpMethod != "POST" { return self.discover }
            paths.append(req.url!.path)
            if paths.count == 1 { throw HTTP.Status(code:404) }
            return self.answer
        },activeSlots:{ [self.slots[0]] },lookup:{ $0 })
        _ = try await provider.generate("Analizza",complex:true)
        XCTAssertEqual(paths.count,2)
        XCTAssertTrue(paths[0].contains("pro-test")); XCTAssertTrue(paths[1].contains("flash-test"))
    }
    func testNoConsentPreventsNetworkCalls() async {
        prefs.set(false,forKey:"aiConsent")
        let provider = Gemini(send:{ _ in XCTFail("Richiesta senza consenso"); return Data() })
        do { _ = try await provider.generate("Domanda"); XCTFail("Manca il controllo consenso") }
        catch { XCTAssertTrue(error is FRBError) }
    }
}

