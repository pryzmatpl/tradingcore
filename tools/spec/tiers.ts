/**
 * TradingCore evidence-tier vocabulary.
 *
 * Every claim in this release tree carries one of four tiers. A number without
 * its tier is not allowed to appear as a result:
 *
 *  - `measured`  a tool ran and produced the number; the artefact is evidence.
 *  - `modelled`  a model produced the number; the model and inputs are evidence.
 *  - `derived`   the number follows from other artefacts; the derivation is evidence.
 *  - `absent`    no artefact exists; the reason and the command that would fill
 *                it are recorded instead. An absence is never a pass.
 *
 * Release-gate outcomes are a separate closed vocabulary: `pass`, `fail`,
 * `not_run`, `inconclusive`. A gate that did not run is `not_run`, never `pass`.
 */

export const ENVELOPE_TIERS = ["measured", "modelled", "derived", "absent"] as const;
export type EnvelopeTier = (typeof ENVELOPE_TIERS)[number];

export const GATE_OUTCOMES = ["pass", "fail", "not_run", "inconclusive"] as const;
export type GateOutcome = (typeof GATE_OUTCOMES)[number];

export const TIER_DESCRIPTIONS: Readonly<Record<EnvelopeTier, string>> = {
  measured: "A tool ran and produced the number; the artefact is the evidence.",
  modelled: "A model produced the number; the model and its inputs are the evidence.",
  derived: "The number follows from other artefacts; the derivation is the evidence.",
  absent: "No artefact exists; reason and filling command are recorded. Absence is never a pass.",
};

export interface ClaimRecord {
  readonly subject: string;
  readonly tier: EnvelopeTier;
  readonly artefact: string | null;
  readonly tool: string | null;
  readonly note: string;
}

export function isEnvelopeTier(value: unknown): value is EnvelopeTier {
  return typeof value === "string" && (ENVELOPE_TIERS as readonly string[]).includes(value);
}

export function isGateOutcome(value: unknown): value is GateOutcome {
  return typeof value === "string" && (GATE_OUTCOMES as readonly string[]).includes(value);
}

export function assertEnvelopeTier(value: unknown, label = "tier"): EnvelopeTier {
  if (!isEnvelopeTier(value)) {
    throw new RangeError(
      `${label} must be one of ${ENVELOPE_TIERS.join(", ")}; got ${String(value)}`,
    );
  }
  return value;
}

export function assertGateOutcome(value: unknown, label = "outcome"): GateOutcome {
  if (!isGateOutcome(value)) {
    throw new RangeError(
      `${label} must be one of ${GATE_OUTCOMES.join(", ")}; got ${String(value)}`,
    );
  }
  return value;
}

/**
 * Validate a claim record: absent claims must name the command/reason that
 * would fill them, non-absent claims must name an artefact.
 */
export function validateClaimRecord(claim: ClaimRecord): void {
  assertEnvelopeTier(claim.tier, `claim ${claim.subject}`);
  if (!claim.subject || !claim.note) throw new RangeError("claim requires subject and note");
  if (claim.tier === "absent") {
    if (claim.artefact !== null)
      throw new RangeError(`absent claim ${claim.subject} must not name an artefact`);
    if (!claim.note.trim())
      throw new RangeError(`absent claim ${claim.subject} must explain why it is absent`);
  } else if (!claim.artefact) {
    throw new RangeError(`${claim.tier} claim ${claim.subject} must name an artefact`);
  }
}

/** A gate is closed only when its outcome is `pass`. */
export function gateIsClosed(outcome: GateOutcome): boolean {
  return outcome === "pass";
}
