#!/usr/bin/env python3
"""
Advisory domain validator for Genesys USB Hub safety invariants in fwupd.
"""

from pathlib import Path

from governance_tools.validator_interface import DomainValidator, ValidatorResult


class GenesysQuirkSafetyValidator(DomainValidator):
    REQUIRED_P34_PIDS = ("USB\\VID_17EF&PID_1121", "USB\\VID_17EF&PID_1122", "USB\\VID_17EF&PID_1123")
    REQUIRED_FLAGS = ("verify-project", "proxy-required")

    @property
    def rule_ids(self) -> list[str]:
        return ["gl-hub-vendor-cmd", "GENESYS-P34-001"]

    def validate(self, payload: dict) -> ValidatorResult:
        quirk_text = payload.get("quirk_text", "")
        quirk_path = payload.get("quirk_path")
        if not quirk_text and quirk_path:
            path = Path(quirk_path)
            if path.is_file():
                quirk_text = path.read_text(encoding="utf-8")

        if not quirk_text:
            return ValidatorResult(
                ok=True,
                rule_ids=self.rule_ids,
                evidence_summary="No Genesys quirk diff payload supplied",
                metadata={"mode": "advisory"},
            )

        warnings: list[str] = []
        sections = quirk_text.split("[")
        for section in sections[1:]:
            header, _, body = section.partition("]")
            if header in self.REQUIRED_P34_PIDS:
                for flag in self.REQUIRED_FLAGS:
                    if flag not in body:
                        warnings.append(
                            f"GENESYS-P34-001: '{header}' missing required safety flag '{flag}'"
                        )

        return ValidatorResult(
            ok=len(warnings) == 0,
            rule_ids=self.rule_ids,
            warnings=warnings,
            evidence_summary=f"Checked P34 safety flags across {len(self.REQUIRED_P34_PIDS)} target PIDs",
            metadata={"mode": "advisory"},
        )
