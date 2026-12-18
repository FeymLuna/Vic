// VicBrain: Gemma 4 (or any GGUF) via llama.cpp, inside Vic's process (V-012, Feym 2026-12-18).
//
// No server, no socket: llama.cpp's shared libraries (the official b10621 release DLLs fetched by
// tools/fetch-llama.ps1) are loaded at RUNTIME with LoadLibrary/dlopen, so
//  - Vic builds without the Vulkan SDK or a llama.cpp build (only the pinned headers in include/),
//  - a missing runtime is a clean "missing" state instead of a DLL load error at startup.
//
// One worker thread does all heavy work (load, prompt eval, sampling). GDScript calls the async
// methods and collects results with poll(); nothing blocks the render thread.
#ifndef VICBRAIN_H
#define VICBRAIN_H

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>

#include <atomic>
#include <condition_variable>
#include <deque>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

struct llama_model;
struct llama_context;

namespace godot {

class VicBrain : public RefCounted {
	GDCLASS(VicBrain, RefCounted)

protected:
	static void _bind_methods();

public:
	VicBrain();
	~VicBrain();

	// Loads llama.cpp's shared libraries from lib_dir (llama.dll/ggml*.dll or libllama.so/...)
	// and registers the GPU/CPU backends found there. Synchronous, cheap. false -> last_error().
	bool open_runtime(const String &lib_dir);
	// Async. params: n_gpu_layers (int, <0 = all), n_ctx, n_threads (0 = default), flash_attn
	// ("on"/"off"/"auto"), kv_type ("f16"/"q8_0"/"q4_0"), swa_full (bool).
	// poll() later yields {type:"loaded", ok, detail, ms}.
	void load_model(const String &path, const Dictionary &params);
	// Async. params: n_predict, temperature, top_k, top_p, min_p, seed, stop (Array of String),
	// logit_bias (Array of [id or String, float or false]), dry_multiplier, dry_base,
	// dry_allowed_length, dry_penalty_last_n, dry_sequence_breakers (Array of String).
	// The prompt is tokenized with BOS (when the model wants one) and special tokens parsed.
	// poll() yields {type:"token", text} ... then {type:"done", stopped_by, timings} or {type:"error"}.
	void complete(const String &prompt, const Dictionary &params);
	// Stops the running completion after the current token. Safe from any thread.
	void cancel();
	// Frees model and context (on the worker), then joins the worker. Blocks until done.
	void unload();
	// Events since the last call, oldest first.
	Array poll();
	// Synchronous, only valid once loaded and while idle: [{id, piece}, ...] without BOS.
	Array tokenize_pieces(const String &text);

	bool is_runtime_open() const { return lib_llama_ != nullptr; }
	bool is_loaded() const { return loaded_.load(); }
	bool is_busy() const { return busy_.load() > 0; }
	String last_error() const;

private:
	void worker_loop();
	void post_job(std::function<void()> job);
	void push_event(const Dictionary &ev);
	void do_load(std::string path, Dictionary params);
	void do_complete(uint64_t id, std::string prompt, Dictionary params);
	void do_free();
	std::vector<int32_t> tokenize(const std::string &text, bool add_special, bool parse_special) const;
	std::string piece(int32_t token, bool special) const;

	void *lib_llama_ = nullptr;
	void *lib_ggml_ = nullptr;
	std::string error_;
	mutable std::mutex error_mtx_;

	llama_model *model_ = nullptr;
	llama_context *ctx_ = nullptr;
	int n_swa_ = 0;                         // 0 = no SWA limit on prefix reuse
	std::vector<int32_t> cached_;           // tokens currently in the KV cache (seq 0)

	std::thread worker_;
	std::mutex jobs_mtx_;
	std::condition_variable jobs_cv_;
	std::deque<std::function<void()>> jobs_;
	bool quit_ = false;

	std::mutex events_mtx_;
	Array events_;

	// Every completion gets an id; cancel() cancels all ids issued so far. A plain flag would be
	// reset by the next complete() before the old job ever saw it.
	std::atomic<uint64_t> next_id_{ 0 };
	std::atomic<uint64_t> cancel_upto_{ 0 };
	std::atomic<int> busy_{ 0 };      // queued + running jobs
	std::atomic<bool> loaded_{ false };
};

} // namespace godot

#endif // VICBRAIN_H
