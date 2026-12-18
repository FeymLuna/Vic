#include "vicbrain.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include "llama.h"

#include <chrono>
#include <cmath>
#include <cstring>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <dlfcn.h>
#endif

using namespace godot;

// ---------------------------------------------------------------------------------------------
// Runtime binding: llama.cpp is loaded as shared libraries at runtime. The headers in include/
// are pinned to the same release (b10621) as the DLLs, so the struct layouts match.

namespace {

struct Api {
#define VB_FN(name) decltype(&::name) name = nullptr;
	VB_FN(llama_backend_init)
	VB_FN(llama_log_set)
	VB_FN(llama_model_default_params)
	VB_FN(llama_context_default_params)
	VB_FN(llama_sampler_chain_default_params)
	VB_FN(llama_model_load_from_file)
	VB_FN(llama_model_free)
	VB_FN(llama_init_from_model)
	VB_FN(llama_free)
	VB_FN(llama_model_get_vocab)
	VB_FN(llama_model_n_swa)
	VB_FN(llama_n_ctx)
	VB_FN(llama_vocab_n_tokens)
	VB_FN(llama_vocab_is_eog)
	VB_FN(llama_tokenize)
	VB_FN(llama_token_to_piece)
	VB_FN(llama_batch_get_one)
	VB_FN(llama_decode)
	VB_FN(llama_get_memory)
	VB_FN(llama_memory_clear)
	VB_FN(llama_memory_seq_rm)
	VB_FN(llama_memory_seq_pos_min)
	VB_FN(llama_sampler_chain_init)
	VB_FN(llama_sampler_chain_add)
	VB_FN(llama_sampler_init_logit_bias)
	VB_FN(llama_sampler_init_dry)
	VB_FN(llama_sampler_init_top_k)
	VB_FN(llama_sampler_init_top_p)
	VB_FN(llama_sampler_init_min_p)
	VB_FN(llama_sampler_init_temp)
	VB_FN(llama_sampler_init_dist)
	VB_FN(llama_sampler_sample)
	VB_FN(llama_sampler_accept)
	VB_FN(llama_sampler_free)
	VB_FN(ggml_backend_load_all_from_path)
#undef VB_FN
};

Api g_api;
bool g_api_ok = false;

// llama.cpp log: keep only warnings and errors, the last few lines, for diagnostics.
std::mutex g_log_mtx;
std::deque<std::string> g_log;

void log_cb(enum ggml_log_level level, const char *text, void *) {
	if (level != GGML_LOG_LEVEL_WARN && level != GGML_LOG_LEVEL_ERROR) {
		return;
	}
	std::lock_guard<std::mutex> lk(g_log_mtx);
	g_log.emplace_back(text ? text : "");
	while (g_log.size() > 12) {
		g_log.pop_front();
	}
}

std::string log_tail() {
	std::lock_guard<std::mutex> lk(g_log_mtx);
	std::string s;
	for (const auto &l : g_log) {
		s += l;
	}
	return s;
}

void *open_lib(const std::string &path) {
#ifdef _WIN32
	// Wide path; dependencies (ggml.dll, ggml-base.dll) resolve from the DLL's own folder.
	int n = MultiByteToWideChar(CP_UTF8, 0, path.c_str(), -1, nullptr, 0);
	std::wstring w(n, L'\0');
	MultiByteToWideChar(CP_UTF8, 0, path.c_str(), -1, &w[0], n);
	return (void *)LoadLibraryExW(w.c_str(), nullptr,
			LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
#else
	return dlopen(path.c_str(), RTLD_NOW | RTLD_LOCAL);
#endif
}

void *sym(void *lib, const char *name) {
#ifdef _WIN32
	return (void *)GetProcAddress((HMODULE)lib, name);
#else
	return dlsym(lib, name);
#endif
}

std::string lib_error() {
#ifdef _WIN32
	return "Windows error " + std::to_string(GetLastError());
#else
	const char *e = dlerror();
	return e ? e : "unknown";
#endif
}

std::string to_std(const String &s) {
	CharString u = s.utf8();
	return std::string(u.get_data(), u.length());
}

// Longest prefix of `s` that does not end in the middle of a UTF-8 sequence.
size_t utf8_complete_prefix(const std::string &s) {
	size_t n = s.size();
	size_t i = n;
	int back = 0;
	while (i > 0 && back < 4) {
		unsigned char c = (unsigned char)s[i - 1];
		if ((c & 0xC0) != 0x80) { // lead byte or ASCII
			int need = (c < 0x80) ? 1 : ((c >> 5) == 0x6) ? 2 : ((c >> 4) == 0xE) ? 3 : ((c >> 3) == 0x1E) ? 4 : 1;
			return (back + 1 >= need) ? n : i - 1;
		}
		--i;
		++back;
	}
	return n;
}

double ms_since(std::chrono::steady_clock::time_point t) {
	return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t).count();
}

} // namespace

// ---------------------------------------------------------------------------------------------

void VicBrain::_bind_methods() {
	ClassDB::bind_method(D_METHOD("open_runtime", "lib_dir"), &VicBrain::open_runtime);
	ClassDB::bind_method(D_METHOD("load_model", "path", "params"), &VicBrain::load_model);
	ClassDB::bind_method(D_METHOD("complete", "prompt", "params"), &VicBrain::complete);
	ClassDB::bind_method(D_METHOD("cancel"), &VicBrain::cancel);
	ClassDB::bind_method(D_METHOD("unload"), &VicBrain::unload);
	ClassDB::bind_method(D_METHOD("poll"), &VicBrain::poll);
	ClassDB::bind_method(D_METHOD("tokenize_pieces", "text"), &VicBrain::tokenize_pieces);
	ClassDB::bind_method(D_METHOD("is_runtime_open"), &VicBrain::is_runtime_open);
	ClassDB::bind_method(D_METHOD("is_loaded"), &VicBrain::is_loaded);
	ClassDB::bind_method(D_METHOD("is_busy"), &VicBrain::is_busy);
	ClassDB::bind_method(D_METHOD("last_error"), &VicBrain::last_error);
}

VicBrain::VicBrain() {}

VicBrain::~VicBrain() {
	unload();
}

String VicBrain::last_error() const {
	std::lock_guard<std::mutex> lk(error_mtx_);
	return String::utf8(error_.c_str());
}

bool VicBrain::open_runtime(const String &lib_dir) {
	if (g_api_ok) {
		lib_llama_ = (void *)1; // already bound process-wide (libraries stay loaded)
		return true;
	}
	std::string dir = to_std(lib_dir);
	if (!dir.empty() && dir.back() != '/' && dir.back() != '\\') {
		dir += "/";
	}
#ifdef _WIN32
	const std::string llama_name = "llama.dll", ggml_name = "ggml.dll";
#elif defined(__APPLE__)
	const std::string llama_name = "libllama.dylib", ggml_name = "libggml.dylib";
#else
	const std::string llama_name = "libllama.so", ggml_name = "libggml.so";
#endif
	void *ggml = open_lib(dir + ggml_name);
	void *llama = ggml ? open_lib(dir + llama_name) : nullptr;
	if (!ggml || !llama) {
		std::lock_guard<std::mutex> lk(error_mtx_);
		error_ = "cannot load " + dir + (ggml ? llama_name : ggml_name) + " (" + lib_error() + ")";
		return false;
	}
	Api a;
	std::string missing;
#define VB_LOAD(lib, name)                                     \
	a.name = (decltype(a.name))sym(lib, #name);                \
	if (!a.name) {                                             \
		missing += std::string(missing.empty() ? "" : ", ") + #name; \
	}
	VB_LOAD(llama, llama_backend_init)
	VB_LOAD(llama, llama_log_set)
	VB_LOAD(llama, llama_model_default_params)
	VB_LOAD(llama, llama_context_default_params)
	VB_LOAD(llama, llama_sampler_chain_default_params)
	VB_LOAD(llama, llama_model_load_from_file)
	VB_LOAD(llama, llama_model_free)
	VB_LOAD(llama, llama_init_from_model)
	VB_LOAD(llama, llama_free)
	VB_LOAD(llama, llama_model_get_vocab)
	VB_LOAD(llama, llama_model_n_swa)
	VB_LOAD(llama, llama_n_ctx)
	VB_LOAD(llama, llama_vocab_n_tokens)
	VB_LOAD(llama, llama_vocab_is_eog)
	VB_LOAD(llama, llama_tokenize)
	VB_LOAD(llama, llama_token_to_piece)
	VB_LOAD(llama, llama_batch_get_one)
	VB_LOAD(llama, llama_decode)
	VB_LOAD(llama, llama_get_memory)
	VB_LOAD(llama, llama_memory_clear)
	VB_LOAD(llama, llama_memory_seq_rm)
	VB_LOAD(llama, llama_memory_seq_pos_min)
	VB_LOAD(llama, llama_sampler_chain_init)
	VB_LOAD(llama, llama_sampler_chain_add)
	VB_LOAD(llama, llama_sampler_init_logit_bias)
	VB_LOAD(llama, llama_sampler_init_dry)
	VB_LOAD(llama, llama_sampler_init_top_k)
	VB_LOAD(llama, llama_sampler_init_top_p)
	VB_LOAD(llama, llama_sampler_init_min_p)
	VB_LOAD(llama, llama_sampler_init_temp)
	VB_LOAD(llama, llama_sampler_init_dist)
	VB_LOAD(llama, llama_sampler_sample)
	VB_LOAD(llama, llama_sampler_accept)
	VB_LOAD(llama, llama_sampler_free)
	VB_LOAD(ggml, ggml_backend_load_all_from_path)
#undef VB_LOAD
	if (!missing.empty()) {
		std::lock_guard<std::mutex> lk(error_mtx_);
		error_ = "llama.cpp runtime in " + dir + " lacks: " + missing + " (wrong version? expected b10621)";
		return false;
	}
	g_api = a;
	g_api_ok = true;
	g_api.llama_log_set(log_cb, nullptr);
	// Release builds load their backends (Vulkan, CPU variants) as separate DLLs from this folder.
	g_api.ggml_backend_load_all_from_path(dir.c_str());
	g_api.llama_backend_init();
	lib_llama_ = llama;
	lib_ggml_ = ggml;
	return true;
}

// ---------------------------------------------------------------------------------------------
// Worker plumbing

void VicBrain::post_job(std::function<void()> job) {
	{
		std::lock_guard<std::mutex> lk(jobs_mtx_);
		if (!worker_.joinable()) {
			quit_ = false;
			worker_ = std::thread(&VicBrain::worker_loop, this);
		}
		jobs_.push_back(std::move(job));
	}
	jobs_cv_.notify_one();
}

void VicBrain::worker_loop() {
	for (;;) {
		std::function<void()> job;
		{
			std::unique_lock<std::mutex> lk(jobs_mtx_);
			jobs_cv_.wait(lk, [this] { return quit_ || !jobs_.empty(); });
			if (jobs_.empty()) {
				return; // quit_ and nothing left
			}
			job = std::move(jobs_.front());
			jobs_.pop_front();
		}
		job();
	}
}

void VicBrain::push_event(const Dictionary &ev) {
	std::lock_guard<std::mutex> lk(events_mtx_);
	events_.push_back(ev);
}

Array VicBrain::poll() {
	std::lock_guard<std::mutex> lk(events_mtx_);
	Array out = events_;
	events_ = Array();
	return out;
}

void VicBrain::cancel() {
	cancel_upto_.store(next_id_.load());
}

void VicBrain::unload() {
	cancel();
	if (worker_.joinable()) {
		post_job([this] { do_free(); });
		{
			std::lock_guard<std::mutex> lk(jobs_mtx_);
			quit_ = true;
		}
		jobs_cv_.notify_one();
		worker_.join();
	}
}

// ---------------------------------------------------------------------------------------------
// Model

void VicBrain::load_model(const String &path, const Dictionary &params) {
	if (!g_api_ok) {
		Dictionary ev;
		ev["type"] = "loaded";
		ev["ok"] = false;
		ev["detail"] = "llama.cpp runtime not opened";
		push_event(ev);
		return;
	}
	busy_.fetch_add(1);
	std::string p = to_std(path);
	Dictionary prm = params.duplicate();
	post_job([this, p, prm] { do_load(p, prm); });
}

void VicBrain::do_free() {
	if (ctx_) {
		g_api.llama_free(ctx_);
		ctx_ = nullptr;
	}
	if (model_) {
		g_api.llama_model_free(model_);
		model_ = nullptr;
	}
	cached_.clear();
	loaded_.store(false);
}

void VicBrain::do_load(std::string path, Dictionary params) {
	auto t0 = std::chrono::steady_clock::now();
	do_free();
	Dictionary ev;
	ev["type"] = "loaded";
	llama_model_params mp = g_api.llama_model_default_params();
	mp.n_gpu_layers = (int)params.get("n_gpu_layers", -1);
	model_ = g_api.llama_model_load_from_file(path.c_str(), mp);
	if (!model_) {
		ev["ok"] = false;
		ev["detail"] = String::utf8(("model load failed: " + log_tail()).c_str());
		push_event(ev);
		busy_.fetch_sub(1);
		return;
	}
	llama_context_params cp = g_api.llama_context_default_params();
	cp.n_ctx = (uint32_t)(int)params.get("n_ctx", 8192);
	cp.n_batch = cp.n_ctx < 2048 ? cp.n_ctx : 2048;
	cp.n_seq_max = 1;
	int threads = (int)params.get("n_threads", 0);
	if (threads > 0) {
		cp.n_threads = threads;
		cp.n_threads_batch = threads;
	}
	String fa = params.get("flash_attn", "auto");
	cp.flash_attn_type = fa == "on" ? LLAMA_FLASH_ATTN_TYPE_ENABLED
			: fa == "off"           ? LLAMA_FLASH_ATTN_TYPE_DISABLED
									: LLAMA_FLASH_ATTN_TYPE_AUTO;
	String kv = params.get("kv_type", "f16");
	ggml_type kt = kv == "q8_0" ? GGML_TYPE_Q8_0 : kv == "q4_0" ? GGML_TYPE_Q4_0 : GGML_TYPE_F16;
	cp.type_k = kt;
	cp.type_v = kt;
	// Full-size sliding-window cache: lets a new turn reuse the KV prefix after the previous
	// reply's tail is dropped (otherwise the window may already have evicted what it needs).
	cp.swa_full = (bool)params.get("swa_full", true);
	cp.no_perf = true;
	ctx_ = g_api.llama_init_from_model(model_, cp);
	if (!ctx_) {
		g_api.llama_model_free(model_);
		model_ = nullptr;
		ev["ok"] = false;
		ev["detail"] = String::utf8(("context init failed (VRAM? lower gpu_layers or ctx): " + log_tail()).c_str());
		push_event(ev);
		busy_.fetch_sub(1);
		return;
	}
	n_swa_ = cp.swa_full ? 0 : g_api.llama_model_n_swa(model_);
	cached_.clear();
	loaded_.store(true);
	ev["ok"] = true;
	ev["ms"] = ms_since(t0);
	ev["detail"] = String::utf8(("n_ctx " + std::to_string(g_api.llama_n_ctx(ctx_))).c_str());
	push_event(ev);
	busy_.fetch_sub(1);
}

std::vector<int32_t> VicBrain::tokenize(const std::string &text, bool add_special, bool parse_special) const {
	const llama_vocab *vocab = g_api.llama_model_get_vocab(model_);
	std::vector<int32_t> toks(text.size() + 8);
	int n = g_api.llama_tokenize(vocab, text.c_str(), (int32_t)text.size(), toks.data(), (int32_t)toks.size(), add_special, parse_special);
	if (n < 0) {
		toks.resize(-n);
		n = g_api.llama_tokenize(vocab, text.c_str(), (int32_t)text.size(), toks.data(), (int32_t)toks.size(), add_special, parse_special);
	}
	toks.resize(n > 0 ? n : 0);
	return toks;
}

std::string VicBrain::piece(int32_t token, bool special) const {
	const llama_vocab *vocab = g_api.llama_model_get_vocab(model_);
	char buf[256];
	int n = g_api.llama_token_to_piece(vocab, token, buf, sizeof(buf), 0, special);
	if (n < 0) {
		std::string big(-n, '\0');
		n = g_api.llama_token_to_piece(vocab, token, &big[0], (int32_t)big.size(), 0, special);
		return n > 0 ? big.substr(0, n) : std::string();
	}
	return std::string(buf, n);
}

Array VicBrain::tokenize_pieces(const String &text) {
	Array out;
	if (!loaded_.load() || busy_.load()) {
		return out;
	}
	for (int32_t t : tokenize(to_std(text), false, false)) {
		Dictionary d;
		d["id"] = t;
		d["piece"] = String::utf8(piece(t, false).c_str());
		out.push_back(d);
	}
	return out;
}

// ---------------------------------------------------------------------------------------------
// Completion

void VicBrain::complete(const String &prompt, const Dictionary &params) {
	if (!loaded_.load()) {
		Dictionary ev;
		ev["type"] = "error";
		ev["message"] = "model not loaded";
		push_event(ev);
		return;
	}
	busy_.fetch_add(1);
	const uint64_t id = ++next_id_;
	std::string p = to_std(prompt);
	Dictionary prm = params.duplicate(true);
	post_job([this, id, p, prm] { do_complete(id, p, prm); });
}

void VicBrain::do_complete(uint64_t id, std::string prompt, Dictionary params) {
	auto cancelled = [this, id] { return id <= cancel_upto_.load(); };
	auto t0 = std::chrono::steady_clock::now();
	auto fail = [this](const std::string &msg) {
		Dictionary ev;
		ev["type"] = "error";
		ev["message"] = String::utf8(msg.c_str());
		push_event(ev);
		busy_.fetch_sub(1);
	};
	if (!ctx_) {
		fail("model not loaded");
		return;
	}
	const llama_vocab *vocab = g_api.llama_model_get_vocab(model_);
	const int n_ctx = (int)g_api.llama_n_ctx(ctx_);
	const int n_predict = (int)params.get("n_predict", 200);
	std::vector<int32_t> toks = tokenize(prompt, true, true);
	if (toks.empty()) {
		fail("empty prompt");
		return;
	}
	if ((int)toks.size() + n_predict > n_ctx) {
		fail("prompt too long: " + std::to_string(toks.size()) + " tokens + " + std::to_string(n_predict) + " > n_ctx " + std::to_string(n_ctx));
		return;
	}

	// KV prefix reuse: keep what matches the previous sequence, drop the rest.
	size_t n_common = 0;
	while (n_common < cached_.size() && n_common < toks.size() && cached_[n_common] == toks[n_common]) {
		++n_common;
	}
	if (n_common >= toks.size()) {
		n_common = toks.size() - 1; // at least one token must be decoded to get logits
	}
	llama_memory_t mem = g_api.llama_get_memory(ctx_);
	bool reuse = n_common > 0 && g_api.llama_memory_seq_rm(mem, 0, (llama_pos)n_common, -1);
	if (reuse && n_swa_ > 0) {
		const llama_pos pos_min = g_api.llama_memory_seq_pos_min(mem, 0);
		const llama_pos need = (llama_pos)n_common - n_swa_;
		reuse = pos_min <= (need > 0 ? need : 0);
	}
	if (!reuse) {
		g_api.llama_memory_clear(mem, true);
		n_common = 0;
	}
	cached_.resize(n_common);

	// Sampler chain, same order as llama.cpp's common sampler: bias, DRY, top-k, top-p, min-p, temp, dist.
	llama_sampler *chain = g_api.llama_sampler_chain_init(g_api.llama_sampler_chain_default_params());
	std::vector<llama_logit_bias> biases;
	Array lb = params.get("logit_bias", Array());
	for (int i = 0; i < lb.size(); i++) {
		Array e = lb[i];
		if (e.size() != 2) {
			continue;
		}
		float b = e[1].get_type() == Variant::BOOL ? ((bool)e[1] ? 0.0f : -INFINITY) : (float)(double)e[1];
		if (e[0].get_type() == Variant::STRING) {
			for (int32_t t : tokenize(to_std(e[0]), false, false)) {
				biases.push_back({ t, b });
			}
		} else {
			biases.push_back({ (int32_t)(int64_t)e[0], b });
		}
	}
	if (!biases.empty()) {
		g_api.llama_sampler_chain_add(chain, g_api.llama_sampler_init_logit_bias(g_api.llama_vocab_n_tokens(vocab), (int32_t)biases.size(), biases.data()));
	}
	float dry_mult = (float)(double)params.get("dry_multiplier", 0.0);
	std::vector<std::string> breakers_s;
	std::vector<const char *> breakers;
	if (dry_mult > 0.0f) {
		Array br = params.get("dry_sequence_breakers", Array());
		for (int i = 0; i < br.size(); i++) {
			breakers_s.push_back(to_std(br[i]));
		}
		for (auto &s : breakers_s) {
			breakers.push_back(s.c_str());
		}
		int last_n = (int)params.get("dry_penalty_last_n", n_ctx);
		g_api.llama_sampler_chain_add(chain, g_api.llama_sampler_init_dry(vocab, dry_mult,
				(float)(double)params.get("dry_base", 1.75), (int)params.get("dry_allowed_length", 2),
				last_n < 0 ? n_ctx : last_n, breakers.data(), breakers.size()));
	}
	g_api.llama_sampler_chain_add(chain, g_api.llama_sampler_init_top_k((int)params.get("top_k", 64)));
	g_api.llama_sampler_chain_add(chain, g_api.llama_sampler_init_top_p((float)(double)params.get("top_p", 0.95), 1));
	g_api.llama_sampler_chain_add(chain, g_api.llama_sampler_init_min_p((float)(double)params.get("min_p", 0.0), 1));
	g_api.llama_sampler_chain_add(chain, g_api.llama_sampler_init_temp((float)(double)params.get("temperature", 1.0)));
	int64_t seed = (int64_t)params.get("seed", -1);
	g_api.llama_sampler_chain_add(chain, g_api.llama_sampler_init_dist(seed < 0 ? LLAMA_DEFAULT_SEED : (uint32_t)seed));
	// Like llama-server: the prompt is part of the sampler history, so DRY also sees the prompt.
	for (int32_t t : toks) {
		g_api.llama_sampler_accept(chain, t);
	}

	// Prompt eval (only the part not already cached), in batches.
	const int n_batch = n_ctx < 2048 ? n_ctx : 2048;
	const int n_eval = (int)(toks.size() - n_common);
	for (size_t i = n_common; i < toks.size(); i += n_batch) {
		if (cancelled()) {
			break;
		}
		int n = (int)std::min<size_t>(n_batch, toks.size() - i);
		if (g_api.llama_decode(ctx_, g_api.llama_batch_get_one(&toks[i], n)) != 0) {
			g_api.llama_sampler_free(chain);
			g_api.llama_memory_clear(mem, true);
			cached_.clear();
			fail("prompt decode failed: " + log_tail());
			return;
		}
		cached_.insert(cached_.end(), toks.begin() + i, toks.begin() + i + n);
	}
	const double prompt_ms = ms_since(t0);

	std::vector<std::string> stops;
	Array st = params.get("stop", Array());
	for (int i = 0; i < st.size(); i++) {
		stops.push_back(to_std(st[i]));
	}
	std::string text;     // everything generated (for stop strings)
	size_t emitted = 0;   // bytes of `text` already sent
	std::string stopped_by = "limit";
	int n_gen = 0;
	auto t_gen = std::chrono::steady_clock::now();
	bool decode_failed = false;
	for (; n_gen < n_predict; ++n_gen) {
		if (cancelled()) {
			stopped_by = "cancel";
			break;
		}
		const llama_token tok = g_api.llama_sampler_sample(chain, ctx_, -1);
		if (g_api.llama_vocab_is_eog(vocab, tok)) {
			stopped_by = "eos";
			break;
		}
		text += piece(tok, true);
		bool hit_stop = false;
		for (const auto &s : stops) {
			size_t at = text.find(s, emitted > s.size() ? emitted - s.size() : 0);
			if (at != std::string::npos) {
				text.resize(at);
				hit_stop = true;
			}
		}
		size_t ready = hit_stop ? text.size() : utf8_complete_prefix(text);
		if (ready > emitted) {
			Dictionary ev;
			ev["type"] = "token";
			ev["text"] = String::utf8(text.c_str() + emitted, (int)(ready - emitted));
			push_event(ev);
			emitted = ready;
		}
		if (hit_stop) {
			stopped_by = "word";
			break;
		}
		llama_token one = tok;
		if (g_api.llama_decode(ctx_, g_api.llama_batch_get_one(&one, 1)) != 0) {
			decode_failed = true;
			break;
		}
		cached_.push_back(tok);
	}
	g_api.llama_sampler_free(chain);
	if (decode_failed) {
		g_api.llama_memory_clear(mem, true);
		cached_.clear();
		fail("decode failed: " + log_tail());
		return;
	}
	const double gen_ms = ms_since(t_gen);
	Dictionary timings;
	timings["prompt_n"] = n_eval;
	timings["cache_n"] = (int)n_common;
	timings["prompt_ms"] = prompt_ms;
	timings["predicted_n"] = n_gen;
	timings["predicted_ms"] = gen_ms;
	timings["predicted_per_second"] = gen_ms > 0.0 ? n_gen * 1000.0 / gen_ms : 0.0;
	Dictionary ev;
	ev["type"] = "done";
	ev["stopped_by"] = String(stopped_by.c_str());
	ev["timings"] = timings;
	push_event(ev);
	busy_.fetch_sub(1);
}
