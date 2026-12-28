set -eu
mkdir -p "$B/src"
git -C ../.. archive 842b244d92d763271e2c8b209a661bb34dd1515a | tar -xf - -C "$B/src"
(
    cd "$B/src"
    blood pkg fetch
    for name in business dx logged traced; do
        blood build --release "sample.$name.main" -o "../$name"
    done
)
sh extras.sh
(cd "$B/src" && blood check && blood lint)
python3 builds.py
sh more.sh
