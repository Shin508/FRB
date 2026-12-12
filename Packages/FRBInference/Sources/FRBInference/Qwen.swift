import Foundation
import llama
import os

public actor Qwen {
    public static let shared = Qwen()
    private var running = false
    private var initialized = false
    private init() {}
    private static let inFlight = "frb.qwen.inFlight"

    // A native abort or an OS termination skips defer. Keep the rest of the
    // app usable until the user explicitly retries local inference.
    public static let interruptedAtLaunch = UserDefaults.standard.bool(forKey: inFlight)
    private var paused = Qwen.interruptedAtLaunch
    public func resume() {
        guard !running else { return }
        paused = false
        UserDefaults.standard.removeObject(forKey: Self.inFlight)
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    public func answer(file: URL, system: String, request: String, maxTokens: Int = 320,
                       receive: @MainActor (String) -> Void) async throws -> String {
        guard !paused else {
            throw Failure("L’ultima risposta è stata interrotta. Per riprovare, riattiva Qwen nelle impostazioni del modello locale.")
        }
        guard !running else { throw Failure("L’IA sta già elaborando una richiesta.") }
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw Failure("Scarica Qwen nelle impostazioni dell’IA.")
        }
        guard request.utf8.count <= 64_000, system.utf8.count <= 16_000 else {
            throw Failure("Il testo supera il contesto locale. Seleziona un passaggio più breve.")
        }
        try Task.checkCancellation()
        running = true
        UserDefaults.standard.set(true, forKey: Self.inFlight)
        defer {
            UserDefaults.standard.removeObject(forKey: Self.inFlight)
            running = false
        }
        let process = ProcessInfo.processInfo
        let saving = process.isLowPowerModeEnabled || process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        let budget = min(max(maxTokens, 1), saving ? 192 : 512)
        return try await run(file, system, request, saving, budget, receive)
    }

    private enum Setup: LocalizedError {
        case unavailable
        var errorDescription: String? { "Impossibile avviare Qwen. Controlla il modello e la memoria disponibile." }
    }

    private func run(_ file: URL, _ system: String, _ request: String, _ saving: Bool,
                     _ budget: Int, _ receive: @MainActor (String) -> Void) async throws -> String {
        var params = llama_model_default_params()
        params.use_mmap = true
        // A nil devices pointer means "all devices" in llama.cpp. An explicit
        // empty list keeps model setup and compute on the same path as CI.
        params.n_gpu_layers = 0
        params.devices = .allocate(capacity: 1)
        guard let devices = params.devices else { throw Setup.unavailable }
        devices.initialize(to: nil)
        defer { devices.deinitialize(count: 1); devices.deallocate() }
        func checkMemory(minimum: Int = 320 * 1024 * 1024) throws {
            try Task.checkCancellation()
            if ProcessInfo.processInfo.thermalState == .critical {
                throw Failure("Il dispositivo è troppo caldo. Riprova tra poco.")
            }
            #if !targetEnvironment(simulator)
            let available = Int(os_proc_available_memory())
            if available > 0 && available < minimum {
                throw Failure("Memoria insufficiente. Chiudi altre app e riprova.")
            }
            #endif
        }
        try checkMemory(minimum: 1_300_000_000)
        if !initialized { llama_backend_init(); initialized = true }
        guard let model = llama_model_load_from_file(file.path, params) else {
            throw Setup.unavailable
        }
        defer { llama_model_free(model) }
        try checkMemory()
        guard let vocab = llama_model_get_vocab(model) else { throw Setup.unavailable }
        func escaped(_ value: String) -> String {
            value.replacingOccurrences(of: "<|", with: "‹|")
        }
        let prompt = "<|im_start|>system\n\(escaped(system))<|im_end|>\n<|im_start|>user\n\(escaped(request))<|im_end|>\n<|im_start|>assistant\n"
        var tokens = [llama_token](repeating: 0, count: 3456)
        let count = llama_tokenize(vocab, prompt, Int32(prompt.utf8.count), &tokens, Int32(3456), false, true)
        guard count > 0 else { throw Failure("Il testo supera il contesto locale. Seleziona un passaggio più breve.") }
        var config = llama_context_default_params()
        config.n_ctx = UInt32(max(512, ((Int(count) + budget + 255) / 256) * 256))
        config.n_batch = 64
        config.n_ubatch = 16
        config.n_threads = saving ? 1 : 2
        config.n_threads_batch = saving ? 1 : 2
        config.offload_kqv = false
        config.op_offload = false
        try checkMemory(minimum: 512_000_000)
        guard let ctx = llama_init_from_model(model, config) else { throw Setup.unavailable }
        defer { llama_free(ctx) }
        for start in stride(from: 0, to: Int(count), by: Int(config.n_batch)) {
            try checkMemory()
            let status = tokens.withUnsafeMutableBufferPointer {
                llama_decode(ctx, llama_batch_get_one($0.baseAddress!.advanced(by: start), Int32(min(Int(config.n_batch), Int(count)-start))))
            }
            guard status == 0 else { throw Failure("Qwen non è riuscito a leggere il testo.") }
        }
        guard let sampler = llama_sampler_init_greedy() else { throw Failure("Qwen non disponibile.") }
        defer { llama_sampler_free(sampler) }
        var output = Data()
        var visible = ""
        let clock = ContinuousClock()
        var nextUpdate = clock.now
        var piece = [CChar](repeating: 0, count: 256)
        for index in 0..<budget {
            try checkMemory()
            var token = llama_sampler_sample(sampler, ctx, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            var size = llama_token_to_piece(vocab, token, &piece, 256, 0, false)
            if size < 0 {
                let capacity = -size
                piece = Array(repeating: 0, count: Int(capacity))
                size = llama_token_to_piece(vocab, token, &piece, capacity, 0, false)
            }
            guard size >= 0 else { throw Failure("Token illeggibile.") }
            output.append(contentsOf: piece.prefix(Int(size)).map { UInt8(bitPattern: $0) })
            if clock.now >= nextUpdate, let text = String(data: output, encoding: .utf8), text != visible {
                visible = text
                await receive(text)
                nextUpdate = clock.now.advanced(by: .milliseconds(220))
                try Task.checkCancellation()
            }
            if index + 1 == budget { break }
            let status = withUnsafeMutablePointer(to: &token) { llama_decode(ctx, llama_batch_get_one($0, 1)) }
            guard status == 0 else { throw Failure("Generazione interrotta per memoria insufficiente.") }
        }
        try Task.checkCancellation()
        // A token can end halfway through a UTF-8 scalar.
        let final = String(decoding: output, as: UTF8.self)
        if final != visible { await receive(final) }
        guard !final.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure("Nessuna risposta generata.") }
        return final
    }
}
