#ifndef TRENVOQ_DETACHED_DISPATCHER_DESCRIPTOR_H
#define TRENVOQ_DETACHED_DISPATCHER_DESCRIPTOR_H

#include <array>
#include <cstdint>
#include <string_view>

namespace trenvoq_owned_bootstrap {
enum class DescriptorPurpose { diagnostic, retained_cache };
struct DetachedDispatcherDescriptor {
	std::string_view bridge_sha256;
	std::string_view manifest_sha256;
	std::string_view target_version;
	std::string_view helper_sha256;
	uint32_t helper_size = 0;
};

// This distinct, small signed schema carries ASCII plain strings only.
// Never accept escaped/duplicate keys, signed integer aliases, unknown fields,
// appended bytes or an arbitrary helper name. The caller verifies raw signature
// first; no result here is an install or process-launch grant.
class DescriptorReader {
	std::string_view input;
	size_t pos = 0;

	void space() {
		while (pos < input.size()) {
			const auto c = input[pos];
			if (c != ' ' && c != '\n' && c != '\r' && c != '\t') break;
			++pos;
		}
	}
	bool take(char c) {
		space();
		if (pos == input.size() || input[pos] != c) return false;
		++pos;
		return true;
	}
	bool word(std::string_view &out) {
		if (!take('"')) return false;
		const size_t begin = pos;
		while (pos < input.size() && input[pos] != '"') {
			const unsigned char c = input[pos++];
			if (c < 0x20 || c > 0x7e || c == '\\' || pos - begin > 128) return false;
		}
		if (pos == input.size()) return false;
		out = input.substr(begin, pos++ - begin);
		return true;
	}
	bool number(uint32_t &out) {
		space();
		const size_t begin = pos;
		out = 0;
		while (pos < input.size() && input[pos] >= '0' && input[pos] <= '9') {
			if (pos - begin == 8 || (pos > begin && input[begin] == '0')) return false;
			out = out * 10 + (input[pos++] - '0');
		}
		return pos != begin;
	}
	static bool hex(std::string_view word) {
		if (word.size() != 64) return false;
		for (char c : word) {
			if (!(c >= '0' && c <= '9') && !(c >= 'a' && c <= 'f')) return false;
		}
		return true;
	}
	static bool version(std::string_view word) {
		constexpr std::array<uint32_t, 4> minimum{1, 5, 0, 5};
		std::array<uint32_t, 4> actual{};
		for (unsigned i = 0; i < actual.size(); ++i) {
			const auto dot = word.find('.');
			if ((i == 3) != (dot == std::string_view::npos)) return false;
			const auto piece = word.substr(0, dot);
			if (piece.empty() || piece.size() > 5 || (piece.size() > 1 && piece.front() == '0')) return false;
			for (char c : piece) {
				if (c < '0' || c > '9') return false;
				actual[i] = actual[i] * 10 + (c - '0');
			}
			if (actual[i] > 65535) return false;
			if (i < 3) word.remove_prefix(dot + 1);
		}
		return actual > minimum;
	}
	static bool unseen(unsigned &seen, unsigned flag) {
		if (seen & flag) return false;
		seen |= flag;
		return true;
	}
	bool helper(DetachedDispatcherDescriptor &out) {
		if (!take('{')) return false;
		unsigned seen = 0;
		for (int i = 0; i < 3; ++i) {
			std::string_view key, value;
			if ((i && !take(',')) || !word(key) || !take(':')) return false;
			if (key == "path") {
				if (!unseen(seen, 1) || !word(value) || value != "TrenvoqManagedDispatcher.exe") return false;
			} else if (key == "size") {
				if (!unseen(seen, 2) || !number(out.helper_size) || out.helper_size == 0 || out.helper_size > 32u * 1024 * 1024) return false;
			} else if (key == "sha256") {
				if (!unseen(seen, 4) || !word(out.helper_sha256) || !hex(out.helper_sha256)) return false;
			} else return false;
		}
		return seen == 7 && take('}');
	}

public:
	explicit DescriptorReader(std::string_view raw) : input(raw) {}
	bool read(DetachedDispatcherDescriptor &result, DescriptorPurpose purpose = DescriptorPurpose::diagnostic) {
		DetachedDispatcherDescriptor parsed;
		if (input.empty() || input.size() > 16384 || !take('{')) return false;
		unsigned seen = 0;
		const bool cache = purpose == DescriptorPurpose::retained_cache;
		for (int i = 0; i < (cache ? 8 : 7); ++i) {
			std::string_view key, value;
			if ((i && !take(',')) || !word(key) || !take(':')) return false;
			if (key == "helper") {
				if (!unseen(seen, 64) || !helper(parsed)) return false;
				continue;
			}
			if (!word(value)) return false;
			if (key == "schema") {
				if (!unseen(seen, 1) || value != (cache ? "trenvoq.windows.dispatcher.bundle.v3" : "trenvoq.windows.dispatcher.bundle.v2")) return false;
			} else if (key == "purpose") {
				if (!cache || !unseen(seen, 128) || value != "managed-retained-cache") return false;
			} else if (key == "channel") {
				if (!unseen(seen, 2) || value != "stable") return false;
			} else if (key == "bridge_version") {
				if (!unseen(seen, 4) || value != "1.5.0.5") return false;
			} else if (key == "bridge_sha256") {
				if (!unseen(seen, 8) || !hex(value)) return false;
				parsed.bridge_sha256 = value;
			} else if (key == "target_version") {
				if (!unseen(seen, 16) || !version(value)) return false;
				parsed.target_version = value;
			} else if (key == "target_manifest_sha256") {
				if (!unseen(seen, 32) || !hex(value)) return false;
				parsed.manifest_sha256 = value;
			} else return false;
		}
		if (seen != (cache ? 255u : 127u) || !take('}')) return false;
		space();
		if (pos != input.size()) return false;
		result = parsed;
		return true;
	}
};
} // namespace trenvoq_owned_bootstrap

#endif
