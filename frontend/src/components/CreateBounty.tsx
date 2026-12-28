import { type FormEvent, useState } from "react";
import type { Address } from "viem";
import { useConnection } from "wagmi";
import type { BountyParams, BountyText } from "../bounty";
import { type BountyFormValues, INITIAL_VALUES, parseBountyForm } from "../bountyForm";
import { appChain } from "../wagmi";
import { DATA_MODE } from "../contracts";
import "./CreateBounty.css";

type TextField = Exclude<keyof BountyFormValues, "versions">;

const AMOUNTS: [TextField, string][] = [
  ["reward", "Reward (ETH)"],
  ["submissionBond", "Submission bond (ETH)"],
  ["rejectionBond", "Rejection bond (ETH)"],
  ["disputeBond", "Dispute bond (ETH)"],
];

const PERIODS: [TextField, string][] = [
  ["revealPeriod", "Reveal period (days)"],
  ["decisionPeriod", "Decision period (days)"],
  ["appealPeriod", "Appeal period (days)"],
  ["noticePeriod", "Notice period (days)"],
];

interface Props {
  onCreate: (company: Address, params: BountyParams, text: BountyText) => Promise<void>;
  ready: boolean;
}

export function CreateBounty({ onCreate, ready }: Props) {
  const { address, chainId } = useConnection();
  const [expanded, setExpanded] = useState(false);
  const [values, setValues] = useState(INITIAL_VALUES);
  const [error, setError] = useState("");
  const [created, setCreated] = useState("");
  const [pending, setPending] = useState(false);

  if (!address) {
    return <p className="create-hint">Connect a wallet to post a bounty.</p>;
  }
  if (chainId !== appChain.id) {
    return <p className="create-hint">Switch your wallet to {appChain.name} to post a bounty.</p>;
  }
  const company = address;

  function set<K extends keyof BountyFormValues>(field: K, value: BountyFormValues[K]) {
    setValues((current) => ({ ...current, [field]: value }));
  }

  function close() {
    setExpanded(false);
    setValues(INITIAL_VALUES);
    setError("");
  }

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    setPending(true);
    setError("");
    try {
      const { params, text } = parseBountyForm(values);
      await onCreate(company, params, text);
      setCreated(text.title);
      close();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : String(cause));
    } finally { setPending(false); }
  }

  function input([field, label]: [TextField, string]) {
    return (
      <div className="field" key={field}>
        <label htmlFor={field}>{label}</label>
        <input
          id={field}
          inputMode="decimal"
          value={values[field]}
          onChange={(event) => set(field, event.target.value)}
          required
        />
      </div>
    );
  }

  if (!expanded) {
    return (
      <section className="create-bounty">
        <button
          className="primary create-btn"
          disabled={!ready}
          onClick={() => {
            setCreated("");
            setExpanded(true);
          }}
        >
          Create bounty
        </button>
        {created && (
          <p className="create-success" role="status">
            “{created}” {DATA_MODE === "mock" ? "was added to demo data; no transaction sent." : "was confirmed on the local blockchain."}
          </p>
        )}
      </section>
    );
  }

  return (
    <section className="create-bounty create-bounty-card">
      <div className="create-bounty-header">
        <h2>Create bounty</h2>
        <button className="secondary" onClick={close}>
          Cancel
        </button>
      </div>

      <form onSubmit={handleSubmit} className="create-bounty-form">
        <div className="field">
          <label htmlFor="title">Title</label>
          <input
            id="title"
            value={values.title}
            onChange={(event) => set("title", event.target.value)}
            required
          />
        </div>
        <div className="field">
          <label htmlFor="scope">Scope</label>
          <textarea
            id="scope"
            rows={3}
            value={values.scope}
            onChange={(event) => set("scope", event.target.value)}
            required
          />
        </div>
        <fieldset className="targets">
          <legend>Targets in scope</legend>
          <p className="create-hint">
            One entry per system. Disputes are checked against exactly this version, for example a
            source commit hash or an image digest.
          </p>
          {values.versions.map((version, index) => (
            <div className="target-row" key={index}>
              <input
                aria-label={`Version of target ${index + 1}`}
                placeholder={`Version of target ${index + 1}`}
                value={version}
                onChange={(event) =>
                  set("versions", values.versions.with(index, event.target.value))
                }
                required
              />
              {values.versions.length > 1 && (
                <button
                  type="button"
                  className="secondary"
                  aria-label={`Remove target ${index + 1}`}
                  onClick={() => set("versions", values.versions.toSpliced(index, 1))}
                >
                  Remove
                </button>
              )}
            </div>
          ))}
          <button
            type="button"
            className="secondary submit-btn"
            onClick={() => set("versions", [...values.versions, ""])}
          >
            Add target
          </button>
        </fieldset>
        <div className="field">
          <label htmlFor="knownIssues">Known issues (only the hash is stored)</label>
          <textarea
            id="knownIssues"
            rows={2}
            value={values.knownIssues}
            onChange={(event) => set("knownIssues", event.target.value)}
          />
        </div>

        <div className="field-row">{AMOUNTS.map(input)}</div>
        <div className="field-row">{PERIODS.map(input)}</div>

        {error && (
          <p className="create-error" role="alert">
            {error}
          </p>
        )}
        <button type="submit" className="primary submit-btn" disabled={pending || !ready}>
          {pending ? "Confirming transaction…" : DATA_MODE === "mock" ? "Create bounty (demo)" : "Create bounty"}
        </button>
      </form>
    </section>
  );
}
