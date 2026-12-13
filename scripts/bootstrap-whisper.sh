#!/bin/zsh
set -euo pipefail

project_dir=${0:A:h:h}
vendor_dir="$project_dir/vendor"
whisper_dir="$vendor_dir/whisper.cpp"
whisper_version="v1.9.2"
whisper_commit="306c88f4d1286aec1bf96e544632897886af5501"
whisper_repository="https://github.com/ggml-org/whisper.cpp.git"

mkdir -p "$vendor_dir"

if ! command -v cmake >/dev/null 2>&1; then
  echo "CMake is required to build whisper.cpp." >&2
  echo "Please install CMake and run setup again." >&2
  exit 2
fi

# vendor/whisper.cpp is a submodule: in a fresh clone it is an empty
# directory, and `git -C` there would silently act on the parent repository.
if [[ ! -e "$whisper_dir/.git" ]] && [[ -f "$project_dir/.gitmodules" ]] \
  && git -C "$project_dir" config -f .gitmodules --get-regexp '^submodule\..*\.path$' | grep -q ' vendor/whisper.cpp$'; then
  git -C "$project_dir" submodule update --init --depth 1 vendor/whisper.cpp
fi

if [[ ! -e "$whisper_dir/.git" ]]; then
  rmdir "$whisper_dir" 2>/dev/null || true
  git clone --branch "$whisper_version" --depth 1 "$whisper_repository" "$whisper_dir"
else
  if [[ -n "$(git -C "$whisper_dir" status --porcelain --untracked-files=no)" ]]; then
    echo "Refusing to change whisper.cpp because it contains local tracked changes." >&2
    exit 3
  fi

  if ! git -C "$whisper_dir" cat-file -e "$whisper_commit^{commit}" 2>/dev/null; then
    git -C "$whisper_dir" fetch --depth 1 origin tag "$whisper_version"
  fi
  git -C "$whisper_dir" checkout --detach "$whisper_commit"
fi

actual_commit=$(git -C "$whisper_dir" rev-parse HEAD)
if [[ "$actual_commit" != "$whisper_commit" ]]; then
  echo "Expected whisper.cpp $whisper_version at $whisper_commit, got $actual_commit." >&2
  exit 4
fi

echo "Using whisper.cpp $whisper_version ($actual_commit)"

rm -rf "$whisper_dir/build"

cmake -S "$whisper_dir" -B "$whisper_dir/build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DGGML_METAL=ON \
  -DGGML_OPENMP=OFF \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=27.0
cmake --build "$whisper_dir/build" --config Release --target whisper-cli whisper-server -j

echo "whisper-cli:"
find "$whisper_dir/build" -type f -name whisper-cli -perm -111 -print -quit
echo "whisper-server:"
find "$whisper_dir/build" -type f -name whisper-server -perm -111 -print -quit
