#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
cli="$PWD/bloodline-cli"
map="$PWD/tools/assurance/map.blood"
verify="$PWD/tests/runtime/slice_cli.blood"
model="$PWD/tests/runtime/operation_model.blood"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$cli" new "$tmp/plain"
(
    cd "$tmp/plain"
    "$cli" add slice finance/invoices
    "$cli" add command finance/invoices approve
)
"$cli" new "$tmp/app" --with operations
cd "$tmp/app"
"$cli" add slice finance/invoices
"$cli" add command finance/invoices approve
# Optional persistence helpers must never change the generated application style.
for file in api/finance_invoices_*.blood api/projects.blood; do
    cmp "$file" "$tmp/plain/$file"
done
"$cli" explain finance/invoices > "$tmp/operation.md"
grep -F 'invariant_approve (declared)' "$tmp/operation.md"
grep -F 'api.finance_invoices.create' "$tmp/operation.md"
"$cli" inspect finance/invoices > "$tmp/named.json"
"$cli" inspect > "$tmp/all.json"
"$cli" routes finance/invoices > "$tmp/table"
# Compile the generated public API from a caller outside the route namespace.
cat > api/direct_tests.blood <<'EOF'
namespace api

test "finance invoices can be called from another module" {
    let ctx = projects.Member { project_id: 7 }
    let draft = finance_invoices.ApproveDraft { note: "reviewed" }
    let result = finance_invoices.approve(ctx, 7, move draft)
    assert result is .Ok(data) && data.note == "reviewed"
}
EOF
blood pkg fetch
cp "$model" api/delivery_tests.blood
blood test -k "operations model"
"$cli" test finance/invoices
"$cli" verify finance/invoices
"$cli" verify finance/invoices --json > "$tmp/models.json"
blood run "$map" -- all "$tmp/models.json" > "$tmp/review.md"
grep -F 'finance/invoices finite models 3/3' "$tmp/review.md"
# A missing policy must produce a concrete failing trace, even on valid input.
rules=api/finance_invoices_rules.blood
cp "$rules" "$tmp/original"
sed 's/id == 0 || id != ctx.project_id/id == 0/' "$tmp/original" > "$rules"
if "$cli" verify finance/invoices > "$tmp/negative" 2>&1; then
    echo "Model accepted a foreign project" >&2
    exit 1
fi
grep -F 'Operation counterexample: [Attempt.Foreign]' "$tmp/negative"
if "$cli" verify finance/invoices --json > "$tmp/failed.json"; then exit 1; fi
blood run "$map" -- ssdf "$tmp/failed.json" | grep -F '**failed**'
sed 's/grant.id != 0 \&\& !result.note.trim().is_empty()/grant.id != 0/' "$tmp/original" > "$rules"
if "$cli" verify finance/invoices > "$tmp/broken-invariant" 2>&1; then exit 1; fi
grep -F 'invariant_approve' "$tmp/broken-invariant"
cp "$tmp/original" "$rules"
# A surviving create model must not mask a missing command model.
tests=api/finance_invoices_tests.blood
cp "$tests" "$tmp/all-tests"
sed 's/model finance invoices \/ approve/renamed probe/' "$tmp/all-tests" > "$tests"
if "$cli" verify finance/invoices > "$tmp/missing" 2>&1; then exit 1; fi
grep -F 'Missing model finance invoices / approve' "$tmp/missing"
sed 's/model finance invoices \/ \[execution\]/renamed execution/' "$tmp/all-tests" > "$tests"
if "$cli" verify finance/invoices --json > "$tmp/lost" 2>&1; then exit 1; fi
grep -F 'Missing execution model' "$tmp/lost"
cp "$tmp/all-tests" "$tests"
"$cli" openapi > "$tmp/spec.json"
blood run "$verify" -- "$tmp"
# The inquiry capability must have no send method, even outside tests.
cat > api/wrong_worker.blood <<'EOF'
namespace api
pub fn wrong_worker(job: bloodline_core.InquiryJob<u64>) -> bloodline_core.Outcome {
    job.send({ _target, _id, _n => .Confirmed })
}
EOF
if blood check > "$tmp/worker" 2>&1; then exit 1; fi
grep -F 'send' "$tmp/worker"
rm api/wrong_worker.blood
