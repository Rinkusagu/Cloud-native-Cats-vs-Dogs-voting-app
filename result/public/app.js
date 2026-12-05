(() => {
  // Same-origin /api proxy → backend GET /api/scores
  const apiBase = (window.RESULT_CONFIG && window.RESULT_CONFIG.apiBase) || "";
  const scoresUrl = `${apiBase.replace(/\/$/, "")}/api/scores`;

  const el = {
    nameA: document.getElementById("nameA"),
    nameB: document.getElementById("nameB"),
    pctA: document.getElementById("pctA"),
    pctB: document.getElementById("pctB"),
    countA: document.getElementById("countA"),
    countB: document.getElementById("countB"),
    fillA: document.getElementById("fillA"),
    fillB: document.getElementById("fillB"),
    total: document.getElementById("total"),
  };

  function render(scores) {
    el.nameA.textContent = scores.optionA;
    el.nameB.textContent = scores.optionB;
    el.pctA.textContent = `${scores.percentA}%`;
    el.pctB.textContent = `${scores.percentB}%`;
    el.countA.textContent = `${scores.a} vote${scores.a === 1 ? "" : "s"}`;
    el.countB.textContent = `${scores.b} vote${scores.b === 1 ? "" : "s"}`;
    el.fillA.style.width = `${scores.percentA}%`;
    el.fillB.style.width = `${scores.percentB}%`;
    el.total.textContent = `${scores.total} total vote${scores.total === 1 ? "" : "s"}`;
    el.pctA.style.transform = "scale(1.06)";
    el.pctB.style.transform = "scale(1.06)";
    setTimeout(() => {
      el.pctA.style.transform = "";
      el.pctB.style.transform = "";
    }, 250);
  }

  async function poll() {
    try {
      const res = await fetch(scoresUrl, { headers: { Accept: "application/json" } });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      render(await res.json());
    } catch (err) {
      el.total.textContent = `API unavailable: ${err.message}`;
    }
    setTimeout(poll, 1000);
  }

  poll();
})();
