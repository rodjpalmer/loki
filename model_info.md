# Recommended local models for complex coding

For a machine with an AMD Strix Halo 395+ Max and 128 GB of RAM, using local inference through LM Studio/Unsloth, my expected shortlist is:

| Priority | Model | Approx. size | Expected suitability |
|---|---|---:|---|
| **1** | **Qwen3 Coder Next Q4_K_M** | **48.5 GB** | Best default choice. It is explicitly coding-oriented and fits comfortably in 128 GB, leaving room for the OS, runtime, and KV cache. |
| **2** | **NemoChonk Nano 95B A7B Preview BF16** | **63.3 GB** | Best high-capacity reasoning alternative. It fits, but with less headroom and potentially slower inference. The local **Mistral 5 Nano Preview** entry is a wrapper around these weights—not a separate model. |
| **3** | **Nemotron 3 Nano Omni 30B A3B Reasoning Q4_K_M** | **26.1 GB** | Strong practical balance for complex debugging and multi-step refactoring. More reasoning/general-purpose than coding-specific, but much lighter than the 95B option. |
| **4** | **Gemma 4 31B QAT Q4_0** | **18.9 GB** | Good lightweight general coding model. Also consider **Muse Glimmer 1.5** (17.4 GB) and **Inkling 2 Mini** (18.1 GB) as lighter reasoning alternatives. |

The **Qwen4 35B A3B Abliterated UD Q4_K_M** also fits at 36.1 GB, but I would not make it the default without evaluating its behavior and coding quality specifically.

For complex coding, start with **Qwen3 Coder Next Q4_K_M**, then compare **NemoChonk** and **Nemotron** on the same repository. Keep roughly **20–30 GB of headroom** for the operating system, inference runtime, and context/KV cache—especially because Strix Halo’s integrated GPU shares the system RAM.

The NPU2 Phi/Gemma models are better suited to quick snippets or lightweight assistance, while the image/video models, VAEs, text encoders, and embedding models are not primary choices for code generation.

These are expectations based on model role and memory footprint, not measured benchmark results. The exact local variants in `model_inventory.csv` do not yet have verified benchmark scores.
