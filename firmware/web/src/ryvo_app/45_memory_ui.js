// June's memory list (browser-local; never sent to the device except through chat context).
  // ----- June's memory (this browser) -----
  function renderMemoryList() {
    const wrap = $("memList");
    if (!wrap) return;
    wrap.textContent = "";
    if (!state.memories.length) {
      wrap.appendChild(el("div", "s-sub", "Nothing saved yet. Say \"remember that the fan is above my desk\"."));
      return;
    }
    state.memories.forEach((m, i) => {
      const row = el("div", "s-rt-row");
      const txt = el("span", "s-mem-text", m.text);
      const acts = el("div", "s-rt-actions");
      const editBtn = el("button", "s-btn s-btn-secondary", "Edit");
      editBtn.type = "button";
      editBtn.addEventListener("click", () => {
        const inp = document.createElement("input");
        inp.type = "text";
        inp.className = "s-field";
        inp.value = m.text;
        inp.maxLength = 300;
        const save = el("button", "s-btn s-btn-secondary", "Save");
        save.type = "button";
        const cancel = el("button", "s-btn s-btn-secondary", "Cancel");
        cancel.type = "button";
        const editRow = el("div", "s-step-row");
        editRow.append(inp, save, cancel);
        row.textContent = "";
        row.appendChild(editRow);
        inp.focus();
        cancel.addEventListener("click", () => renderMemoryList());
        save.addEventListener("click", () => {
          const res = memory.editAt(i, inp.value);
          if (res.ok) {
            state.memories = res.list;
            renderMemoryList();
            updateMemoryCount();
            showToast("Saved in this browser", "ok");
          } else if (res.reason === "secret") {
            showToast("June won't store passwords or keys", "err");
          } else {
            showToast(res.error || "Couldn't save", "err");
          }
        });
      });
      const delBtn = el("button", "s-btn-danger", "Delete");
      delBtn.type = "button";
      delBtn.addEventListener("click", () => {
        if (delBtn.dataset.armed === "1") {
          const res = memory.removeAt(i);
          if (res.ok) {
            state.memories = res.list;
            renderMemoryList();
            updateMemoryCount();
          }
        } else {
          delBtn.dataset.armed = "1";
          delBtn.textContent = "Confirm?";
          setTimeout(() => { delBtn.dataset.armed = ""; delBtn.textContent = "Delete"; }, 2500);
        }
      });
      acts.append(editBtn, delBtn);
      row.append(txt, acts);
      wrap.appendChild(row);
    });
  }

  function updateMemoryCount() {
    const c = $("memCount");
    if (c) c.textContent = `${state.memories.length} of ${Memory.MAX_MEMORIES} saved`;
  }

  function addMemoryFromInput() {
    const v = $("memInput").value.trim();
    if (!v) return;
    const res = memory.add(v);
    if (res.ok) {
      state.memories = res.list;
      $("memInput").value = "";
      renderMemoryList();
      updateMemoryCount();
      showToast("Saved in this browser", "ok");
    } else if (res.reason === "secret") {
      showToast("June won't store passwords or keys", "err");
    } else if (res.reason === "full") {
      showToast("Memory is full. Delete something first.", "err");
    } else {
      showToast(res.error || "Couldn't save", "err");
    }
  }

