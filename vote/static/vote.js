(() => {
  const cfg = window.VOTE_CONFIG || {};
  const apiBase = (cfg.apiBase || "").replace(/\/$/, "");
  const api = (path) => `${apiBase}${path}`;

  const status = document.getElementById("status");
  const hint = document.getElementById("apiHint");
  const buttons = document.querySelectorAll("[data-vote]");

  if (hint) {
    hint.textContent = apiBase ? `${apiBase}/api/votes` : "/api/votes (proxied)";
  }

  function setStatus(text, ok = true) {
    status.hidden = false;
    status.textContent = text;
    status.style.color = ok ? "" : "#a33";
  }

  function markPicked(vote) {
    buttons.forEach((btn) => {
      btn.classList.toggle("picked", btn.dataset.vote === vote);
    });
  }

  function newVoterId() {
    if (window.crypto && crypto.randomUUID) {
      return crypto.randomUUID().replace(/-/g, "").slice(0, 16);
    }
    return `${Date.now().toString(16)}${Math.random().toString(16).slice(2, 10)}`.slice(0, 16);
  }

  async function castVote(vote) {
    const label = vote === "a" ? cfg.optionA : cfg.optionB;
    // Fresh id per click so each ballot counts (Results + Grafana move every time)
    const voterId = newVoterId();
    cfg.voterId = voterId;
    buttons.forEach((b) => {
      b.disabled = true;
    });
    setStatus(`Sending vote for ${label}…`);

    try {
      const res = await fetch(api("/api/votes"), {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          "X-Voter-Id": voterId,
        },
        credentials: "same-origin",
        body: JSON.stringify({ vote, voter_id: voterId }),
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) {
        throw new Error(data.error || data.message || `HTTP ${res.status}`);
      }
      if (data.voter_id) {
        cfg.voterId = data.voter_id;
      }
      markPicked(vote);
      setStatus(data.message || `Vote recorded for ${label}.`, true);
    } catch (err) {
      setStatus(`API error: ${err.message}`, false);
    } finally {
      buttons.forEach((b) => {
        b.disabled = false;
      });
    }
  }

  buttons.forEach((btn) => {
    btn.addEventListener("click", () => {
      btn.classList.add("pulse");
      castVote(btn.dataset.vote);
      setTimeout(() => btn.classList.remove("pulse"), 350);
    });
  });
})();
