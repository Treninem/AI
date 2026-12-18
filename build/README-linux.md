# TRENVOQ AI on Linux (x86_64)

The Linux desktop export uses the same Godot project, chat code, local Core protocol and pinned Qwen3 1.7B Q4_K_M weights as Windows. It does not need Ollama, an API key, or an external inference service.

For a reproducible local bundle, install the matching [Godot 4.7.1-stable export templates](https://github.com/godotengine/godot-builds/releases/tag/4.7.1-stable), then obtain the [CPU runtime archive](https://github.com/ggml-org/llama.cpp/releases/tag/b13368) (asset `llama-b13368-bin-ubuntu-x64.tar.gz`) and the [pinned GGUF](https://huggingface.co/ggml-org/Qwen3-1.7B-GGUF). The build script refuses unverified payloads and refuses to overwrite an existing output directory.

```bash
./build/build_linux_bundled.sh /path/to/godot /path/to/llama-b13368-bin-ubuntu-x64.tar.gz \
  /path/to/Qwen3-1.7B-Q4_K_M.gguf build/linux/local-test
./build/linux/local-test/TRENVOQ_AI.x86_64
```

The generated files and model weights are local build inputs/outputs, not Git files. The engine is started only on loopback. Keep the executable and its `core_runtime` directory together. Linux does not use the Windows installer, Windows voice bridge, or Windows updater; these are not part of Linux parity.
