import Foundation
import llama
import os

public actor Qwen {
    public static let shared = Qwen()
    private var running = false
    private init() { llama_backend_init() }

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    public func answer(file: URL, system: String, request: String,
                       receive: @MainActor (String) -> Void) async throws -> String {
        guard !running else { throw Failure("L’IA sta già elaborando una richiesta.") }
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw Failure("Scarica Qwen nelle impostazioni dell’IA.")
        }
        try Task.checkCancellation()
        running = true
        defer { running = false }
        var params = llama_model_default_params()
        params.use_mmap = true
        // Keep weights file-backed. Avoid a second allocation for GPU offload.
        params.n_gpu_layers = 0
        func checkMemory(minimum: Int = 192 * 1024 * 1024) throws {
            try Task.checkCancellation()
            #if !targetEnvironment(simulator)
            let available = Int(os_proc_available_memory())
            if available > 0 && available < minimum {
                throw Failure("Memoria insufficiente. Chiudi altre app e riprova.")
            }
            #endif
        }
        try checkMemory(minimum: 512_000_000)
        guard let model = llama_model_load_from_file(file.path, params) else {
            throw Failure("Impossibile aprire Qwen. Verifica il modello nelle impostazioni.")
        }
        defer { llama_model_free(model) }
        try checkMemory()
        var config = llama_context_default_params()
        config.n_ctx = 4096
        config.n_batch = 128
        config.n_ubatch = 32
        guard let vocab = llama_model_get_vocab(model), let ctx = llama_init_from_model(model, config) else {
            throw Failure("Memoria insufficiente per avviare Qwen.")
        }
        defer { llama_free(ctx) }
        func escaped(_ value: String) -> String {
            value.replacingOccurrences(of: "<|", with: "‹|")
        }
        let prompt = "<|im_start|>system\n\(escaped(system))<|im_end|>\n<|im_start|>user\n\(escaped(request))<|im_end|>\n<|im_start|>assistant\n"
        var tokens = [llama_token](repeating: 0, count: 3456)
        let count = llama_tokenize(vocab, prompt, Int32(prompt.utf8.count), &tokens, Int32(3456), false, true)
        guard count > 0 else { throw Failure("Il testo supera il contesto locale. Seleziona un passaggio più breve.") }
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
        for _ in 0..<640 {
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
                nextUpdate = clock.now.advanced(by: .milliseconds(120))
                try Task.checkCancellation()
            }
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
