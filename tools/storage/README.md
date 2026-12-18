# TRENVOQ storage: verified cold copies

The app continues to read the live chat JSON and Knowledge JSONL as text. This tool is for immutable snapshots or separately exported archives, not for modifying the running app's profile. It does not unlink, replace, migrate or compress the original in place.

Example on a scratch copy:

```sh
python tools/storage/archive_copy.py create copy.jsonl copy.jsonl.gz
python tools/storage/archive_copy.py restore copy.jsonl.gz restored.jsonl --sha256 <returned_sha256> --bytes <returned_bytes>
```

Record the returned SHA-256 and exact original byte count separately from the archive. Restore verifies both the byte count and hash; an interrupted or rejected operation does not publish an invalid final file. The temporary file lives in the output directory so final publication is no-clobber on filesystems supporting hard links, such as NTFS and ext4. If this isn't available, choose a normal local directory. Make snapshots after closing the application or from a consistent external export. The archive is compressed, **not encrypted**; don't publish personal history or data. Do not remove the original on the basis of compression alone.

On the public 40-card Bot-Knowledge reviewed sample (4286695), the helper produced 3847 bytes from 15446 and restored the exact SHA-256. This is not a forecast for the size of the owner's archive or a migration of the installed app.

## Optional FTS5 shortlist experiment

`knowledge_fts5_prototype.py` is a developer experiment, not yet linked into the app. It creates a separate, disposable trigram index with byte offsets into a snapshot, not another copy of the authoritative text. Indexed matching only proposes candidates; keep the existing Godot scorer and source order for production. The Python scorer is only a comparison reference, and equal-score ordering can differ from Godot if it replaces the actual scorer. Queries too short for the index, changed source fingerprint, or a corrupt index fall back in the experiment. Keep the legacy native scan as the production fallback. Run fixtures with `python -m pytest -q tests/test_storage_fts5_prototype.py`.

Measured on one Linux host: on 30,000 synthetic rows (35.24 MB of JSONL), the separate index was approximately 19 MB and built in 0.76 s. Selective, already-cached Python queries were 0.8–2.2 ms with the index vs. 219–282 ms with scanning; not a native application comparison. Ascending shortlist offsets through the current Godot scorer reproduced all seven public-corpus test result arrays (five indexed and two fallback). No evidence yet on Windows, a full production corpus, or the end-to-end time to answer.

Decision before rollout: compare index+source total disk, concurrent memory, import and rebuild cost, I/O on ordinary queries, stale/unavailable fallback, exact result parity and recovery on Windows with data unchanged. The production database stays on its current format until that passes.

### Multilingual parity guard (index schema v2)

A mixed 46-card fixture exposed misses in v1 when Python and Godot lowercased Greek final sigma and Turkish dotted I differently. V2 uses trigram elimination only for an explicitly bounded character set: ASCII, Russian and a few neutral punctuation marks. Rows outside that set are included for native scoring in source order; unsupported queries trigger a scan. Old sidecars are ignored rather than migrated in place. The Godot scorer remains authoritative. This is still an offline experiment and does not change installed app behavior.

On the 46-row parity fixture, v1 matched 38 of 42 ordered native Godot comparisons; v2 matched 42 of 42. A separate 30,000-row warmed Python measurement found selective medians of 1.72–2.13 ms vs. 226.61–268.17 ms scanning, but an all-rows query was slower (304.73 vs. 239.48 ms). The index added 19,030,016 bytes to 35,239,889 bytes of JSONL. Do not enable by default: wide-query candidate bounds, native application latency, memory and disk budgets are not proven.

The offline shortlist now falls back before scoring if candidates exceed 12.5% of recorded rows (with a floor of 64 and maximum of 2,048). Mixed-script rows that must always be included count toward the same budget. Complete candidates are sorted by canonical offset before scoring; a damaged offset takes the scan path. This limits rows and application-side memory, not SQLite wall-clock time. No sidecar migration or app wiring.
