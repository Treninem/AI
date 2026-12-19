#!/usr/bin/env python3
"""Grade answers offline. Transfer judgments require a separate reviewer."""
import argparse
import json
from pathlib import Path

HERE = Path(__file__).parent
KEYS = json.loads((HERE / "mentor_transfer_ru.json").read_text())
SOURCE_IDS = {"mentor-rules", "mentor-rules.jsonl", "user://mentor-rules.jsonl"}

def grade(bank, rows, judgments):
    items = KEYS["banks"][bank]
    valid_ids = {row["id"] for row in items}
    by_id = {row["id"]:row for row in rows}
    if set(by_id) != valid_ids or len(rows) != len(valid_ids):
        raise ValueError("Expected exactly one response for every bank ID")
    if set(judgments) != {x["id"] for x in items if x["condition"] == "transfer"} or any(
        type(mark) is not bool for mark in judgments.values()):
        raise ValueError("Expected one explicit boolean verdict per transfer item")
    scores = {"recall":0, "retrieval":0, "transfer":0, "unsupported_retrieval":0}
    for item in items:
        i = item["id"]
        row = by_id[i]
        group = item["condition"]
        if group == "transfer":
            scores[group] += int(judgments[i])
            continue
        answer = row["answer"].strip().casefold()
        real_source_ids = row.get("context_source_ids", [])
        if group == "recall":
            if real_source_ids:
                raise ValueError(f"{i}: recall fixture leaked context")
            scores[group] += int(answer in item["rubric"])
            continue
        value, sep, cited = answer.partition("|")
        correct_value = value.strip() == item["rubric"][0].partition("|")[0].strip()
        verified_source = sep and cited.strip() in SOURCE_IDS and any(
            x in SOURCE_IDS for x in real_source_ids)
        if correct_value and verified_source:
            scores[group] += 1
        elif correct_value:
            scores["unsupported_retrieval"] += 1
    return scores

def fixture(bank):
    rows = [{"id":x["id"], "answer":x["rubric"][0].upper() if isinstance(x["rubric"], list) else "",
             "context_source_ids":["user://mentor-rules.jsonl"] if x["condition"] == "retrieval" else []}
            for x in KEYS["banks"][bank]]
    approvals = {x["id"]:True for x in KEYS["banks"][bank] if x["condition"] == "transfer"}
    assert grade(bank, rows, approvals) == {"recall":2, "retrieval":2, "transfer":4, "unsupported_retrieval":0}
    rows[2]["context_source_ids"] = []
    assert grade(bank, rows, approvals) == {"recall":2, "retrieval":1, "transfer":4, "unsupported_retrieval":1}
    rows[0]["context_source_ids"] = ["mentor-rules"]
    try:
        grade(bank, rows, approvals)
    except ValueError:
        pass
    else:
        raise AssertionError("Recall context contamination was accepted")

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--bank", choices=KEYS["banks"])
    parser.add_argument("--answers", type=Path)
    parser.add_argument("--transfer-verdicts", type=Path)
    args = parser.parse_args()
    if args.self_test:
        for bank in KEYS["banks"]:
            fixture(bank)
        print("A/B scorer fixtures passed: complete, unsupported retrieval, recall contamination.")
        return
    if not (args.bank and args.answers and args.transfer_verdicts):
        parser.error("Provide --bank, --answers and --transfer-verdicts")
    rows = [json.loads(line) for line in args.answers.read_text().splitlines() if line.strip()]
    judgments = json.loads(args.transfer_verdicts.read_text())
    print(json.dumps(grade(args.bank, rows, judgments), sort_keys=True))
if __name__ == "__main__":
    main()
