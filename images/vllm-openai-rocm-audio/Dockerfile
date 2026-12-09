# The audio image, ai-hosting/vllm-openai-rocm-audio: vLLM's ROCm image at the pinned release, by
# its digest, with the decoders of vLLM's audio extra it ships without, which the strix-halo audio
# row serves from. hosting engine install and update build it, tagged with the release.
# See context/engines.md, "The audio image".
FROM vllm/vllm-openai-rocm:v0.35.0@sha256:6735b43d690efc66934ccd55485913b68350de626b832b07cd27f53763256ea7
RUN uv pip install --system av==19.0.2 soundfile==0.14.0 soxr==1.2.0
ENV MIOPEN_FIND_MODE=FAST
