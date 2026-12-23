"""Notify the configured reviewer only after a Shiny queue has been verified."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

TASKS = {
    "W01": "Duplicate adjudication",
    "W04": "Screening conflict resolution",
    "W04-validation": "Manual screening validation",
    "W08": "Annotation adjudication",
    "W08b": "Citation-chasing duplicate adjudication",
}


def notify(stage, count):
    task = TASKS[stage]
    if count == 0:
        return
    if count < 0:
        raise ValueError("Invalid review count")
    recipient = os.getenv("REVIEW_EMAIL") or os.environ["SMTP_USERNAME"]
    if not recipient.strip() or len(recipient.splitlines()) != 1:
        raise ValueError("Invalid review recipient")
    app = os.getenv("ADJUDICATION_APP_URL") or "https://01a0f774-a1a3-dab9-3d3f-f86402fc6d81.share.connect.posit.cloud"
    run = "{GITHUB_SERVER_URL}/{GITHUB_REPOSITORY}/actions/runs/{GITHUB_RUN_ID}".format(**os.environ)
    instruction = ("Select Review citation-chasing cases in W08b."
                   if stage == "W08b" else f"Open the {stage.split('-')[0]} review queue.")
    payload = {
        "recipient": recipient,
        "pending_count": count,
        "subject": f"LivingEvidenceMap: {stage} review ready - {count} case(s)",
        "body_text": f"{task}\nCases published for review: {count}\n\n{instruction}\n{app}\n\nWorkflow run:\n{run}",
    }
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "review.json"
        path.write_text(json.dumps(payload), encoding="utf-8")
        subprocess.run(["Rscript", "scripts/updater/workflow_01_send_review_email.R",
                        "--payload", str(path)], check=True)


if __name__ == "__main__":
    notify(sys.argv[1], int(sys.argv[2]))
