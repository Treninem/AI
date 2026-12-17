"""Small held-out source-support audit for the build-only evidence selector.

Run from the repository root. Default mode reports failures without hiding
them; --enforce makes any false support or missed support a failing gate.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path

from tools.knowledge_pack.select_article_evidence import select_evidence


FIXTURE = Path(__file__).parent / "fixtures" / "evidence_entailment_real_excerpt.json"


def audit(fixture_path: Path = FIXTURE) -> dict:
    fixture = json.loads(fixture_path.read_text(encoding="utf-8"))
    articles = fixture["articles"]
    counts = {"true_support": 0, "true_abstain": 0,
              "false_support": 0, "missed_support": 0}
    failures = []
    for case in fixture["cases"]:
        evidence = select_evidence(case["query"], articles)
        predicted = evidence is not None
        if evidence and not any(evidence["excerpt"] in passage
                                for article in articles for passage in article["passages"]):
            raise AssertionError(f"excerpt without a supplied source: {case['id']}")
        category = ("true_support" if predicted else "missed_support") if case["supports"] else (
            "false_support" if predicted else "true_abstain")
        counts[category] += 1
        if category in {"false_support", "missed_support"}:
            failures.append({"id": case["id"], "kind": category})
    return {"cases": len(fixture["cases"]), "counts": counts, "failures": failures}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--enforce", action="store_true", help="fail on any mislabeled support decision")
    parser.add_argument("--fixture", type=Path, default=FIXTURE,
                        help="public labeled excerpt fixture; defaults to original diagnostic")
    args = parser.parse_args()
    result = audit(args.fixture)
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return int(args.enforce and bool(result["failures"]))


if __name__ == "__main__":
    raise SystemExit(main())
