#ifndef TQ_ORDINARY_KNOWN_FOLDER_H
#define TQ_ORDINARY_KNOWN_FOLDER_H

namespace trenvoq_ordinary_known_folder {
// Windows SDK FOLDERID_LocalAppData (KnownFolders.h).
// Keep one value for all Windows updater stages and avoid an extra link input.
template <class Guid>
constexpr Guid local_app_data() noexcept {
	return {0xf1b32785, 0x6fba, 0x4fcf, {0x9d, 0x55, 0x7b, 0x8e, 0x7f, 0x15, 0x70, 0x91}};
}
}
#endif
