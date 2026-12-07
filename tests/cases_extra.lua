-- tests/cases_extra.lua — extra regression cases beyond the ten spec-mandated
-- ones (visual-selection path, emptied-root persistence). Same registrar
-- contract as tests/cases.lua; tests/run.lua loads both.

return function(S, case)
  local eq, ok = S.eq, S.ok
  local contains, absent = S.contains, S.absent
  local repo, enter, open, write_file = S.repo, S.enter, S.open, S.write_file
  local add = S.add
  local fake_clipboard, with_notify_spy, joined, reg_text, no_clipboard =
    S.fake_clipboard, S.with_notify_spy, S.joined, S.reg_text, S.no_clipboard

  case("11 selection: charwise cols and linewise whole-line comment", function(cr)
    local dir = repo("review")
    enter(dir)
    write_file(dir .. "/sel.lua", { "line one", "0123456789abcdef", "line three", "line four" })
    local buf = open(dir .. "/sel.lua")
    local comments = require("clipreview.comments")
    local keys = function(k)
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(k, true, false, true), "x", false)
    end
    local ui = require("clipreview.ui")
    local prev_editor = ui.edit_multiline
    ui.edit_multiline = function(_, cb)
      cb("selection note")
    end
    local okbody, err = pcall(function()
      vim.api.nvim_win_set_cursor(0, { 2, 6 })
      keys("vll<Esc>")
      local id = cr.comment_selection()
      ok(type(id) == "number", "comment_selection() id")
      local view = comments.view(id)
      eq(view.cols, { 6, 9 }, "charwise selection cols")
      eq(view.start_line, 2, "charwise selection start_line")
      eq(view.end_line, 2, "charwise selection end_line")
      eq(comments.snippet(view).lines, { "678" }, "charwise selection snippet")
      contains(cr.build(), "\n1. sel.lua:2:7-9\n", "charwise selection location")

      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      keys("Vj<Esc>")
      local line_id = cr.comment_selection()
      ok(type(line_id) == "number", "linewise comment_selection() id")
      local line_view = comments.resolve(line_id)
      ok(line_view ~= nil, "linewise resolve")
      eq(line_view.cols, nil, "linewise cols")
      eq(line_view.has_cols, false, "linewise has_cols")
      eq(line_view.start_line, 2, "linewise start_line")
      eq(line_view.end_line, 3, "linewise end_line")
      contains(cr.build(), "sel.lua:2-3", "linewise location")
    end)
    ui.edit_multiline = prev_editor
    if not okbody then
      error(err, 0)
    end
  end)

  case("12 persistence does not resurrect deleted or cleared comments", function(cr)
    local dir = repo("review")
    enter(dir)
    write_file(dir .. "/persist.lua", { "p1", "p2" })
    local buf = open(dir .. "/persist.lua")
    local persist = require("clipreview.persist")
    local root = require("clipreview.scope").root(buf)
    local ppath = persist.path(root)
    local json = function()
      return table.concat(vim.fn.readfile(ppath), "\n")
    end

    -- Isolate restore() from unrelated persisted roots on this machine.
    local orig_load_all = persist.load_all
    persist.load_all = function()
      return {}
    end
    local oksetup, errsetup = pcall(cr.setup, { persist = true })
    persist.load_all = orig_load_all
    if not oksetup then
      error(errsetup, 0)
    end

    local okbody, err = pcall(function()
      local id = add(cr, buf, { start_line = 1, end_line = 1, text = "delete me" })
      eq(vim.fn.filereadable(ppath), 1, "json file after add")
      eq(#persist.load(root), 1, "records after add")
      eq(cr.delete(id), true, "delete() return")
      eq(#persist.load(root), 0, "records after delete")
      contains(json(), '"records":[]', "empty record set after delete")

      add(cr, buf, { start_line = 2, end_line = 2, text = "clear me" })
      eq(#persist.load(root), 1, "records after second add")
      eq(cr.clear("all"), 1, "clear() count")
      eq(#persist.load(root), 0, "records after clear")
      contains(json(), '"records":[]', "empty record set after clear")
    end)

    persist.load_all = orig_load_all
    cr.setup({ persist = false })
    pcall(vim.fn.delete, ppath)
    pcall(vim.fn.delete, ppath .. ".tmp")
    pcall(vim.fn.delete, vim.fs.dirname(ppath), "d")
    if not okbody then
      error(err, 0)
    end
  end)

  case("13 inline callout above the commented block", function(cr)
    local dir = repo("review")
    enter(dir)
    write_file(dir .. "/callout.lua", { "one", "two", "three", "four" })
    local buf = open(dir .. "/callout.lua")
    local comments = require("clipreview.comments")
    local ns = vim.api.nvim_get_namespaces()["clipreview"]
    local details = function(id)
      local rec = comments.get(id)
      local res = vim.api.nvim_buf_get_extmark_by_id(buf, ns, rec.extmark, { details = true })
      return res[3] or {}, rec.extmark
    end
    -- Text of the virtual lines, chunk highlights dropped.
    local callout = function(d)
      local out = {}
      for _, line in ipairs(d.virt_lines or {}) do
        local text = {}
        for _, chunk in ipairs(line) do text[#text + 1] = chunk[1] end
        out[#out + 1] = table.concat(text)
      end
      return table.concat(out, "\n")
    end

    local okbody, err = pcall(function()
      local id = add(cr, buf, { start_line = 1, end_line = 2, text = "first thought" })
      local d, mark = details(id)
      -- Neovim cannot draw virt_lines_above the first buffer line, so that callout flips below.
      eq(d.virt_lines_above, false, "callout on line 1 is drawn below the anchor")
      eq(vim.trim(d.sign_text), "▌", "sign drawn with the callout")
      contains(callout(d), "╭─ ", "callout corner")
      contains(callout(d), "💬 first thought", "callout text")

      eq(cr.edit(id, "changed text"), true, "edit() return")
      local after, mark2 = details(id)
      eq(mark2, mark, "same extmark id after edit")
      eq(vim.trim(after.sign_text), "▌", "sign kept after the update")
      contains(callout(after), "changed text", "callout text after the update")
      absent(callout(after), "first thought", "stale callout text replaced")

      local multi = add(cr, buf, { start_line = 3, end_line = 3, text = "line one\nline two" })
      local md = details(multi)
      eq(md.virt_lines_above, true, "callout is drawn above a block below line 1")
      eq(#md.virt_lines, 2, "one virtual line per comment line")
      contains(callout(md), "│     line two", "aligned continuation line")
      absent(callout(md), "╰─", "no bottom corner")

      -- Re-anchored (restored) records get the callout as well.
      local restored = assert(comments.restore({
        file = dir .. "/callout.lua", start_line = 1, end_line = 2, text = "restored note",
        fingerprint = require("clipreview.snippet").fingerprint({ "one", "two" }),
      }))
      eq(comments.anchor(restored, buf), true, "restored record re-anchors")
      local rd = details(restored)
      eq(rd.virt_lines_above, false, "callout stays below on a re-anchored line-1 mark")
      contains(callout(rd), "restored note", "re-anchored callout text")

      cr.setup({ preview = { enabled = false } })
      local quiet = add(cr, buf, { start_line = 4, end_line = 4, text = "no callout" })
      local qd = details(quiet)
      eq(qd.virt_lines, nil, "no callout when the preview is disabled")
      eq(vim.trim(qd.sign_text), "▌", "sign still drawn when the preview is disabled")

      local payload = cr.build()
      absent(payload, "╭─", "payload has no callout corner")
      absent(payload, "💬", "payload has no callout bubble")
      contains(payload, "Comment: changed text", "payload keeps the comment text")

      local detached = assert(comments.restore({
        file = dir .. "/callout.lua", start_line = 1, end_line = 1, text = "detached",
      }))
      ok(pcall(cr.edit, detached, "detached text"), "detached record edit does not throw")
    end)
    cr.setup({})
    if not okbody then
      error(err, 0)
    end
  end)

  case("14 extmark span: whole-line range covers exactly its lines, first-line callout visible", function(cr)
    local dir = repo("review")
    enter(dir)
    write_file(dir .. "/span.lua", { "one", "two", "three", "four", "five", "six" })
    local buf = open(dir .. "/span.lua")
    local comments = require("clipreview.comments")
    local ns = vim.api.nvim_get_namespaces()["clipreview"]
    local details = function(id)
      local rec = comments.get(id)
      return (vim.api.nvim_buf_get_extmark_by_id(buf, ns, rec.extmark, { details = true }))[3] or {}
    end
    local end_row = function(id) return details(id).end_row end

    local okbody, err = pcall(function()
      -- Whole-line anchors end on the last covered row (0-indexed) with col 0; the old
      -- encoding ended one row further, so the highlight/sign bled into the next line.
      local range = add(cr, buf, { start_line = 2, end_line = 4, text = "range" })
      eq(end_row(range), 3, "2-4 anchor ends on row 3")
      eq(details(range).end_col, 0, "whole-line anchor ends at col 0")
      local view = comments.view(range)
      eq({ view.start_line, view.end_line }, { 2, 4 }, "2-4 resolves to lines 2-4")

      local single = add(cr, buf, { start_line = 5, end_line = 5, text = "single" })
      eq(end_row(single), 4, "5-5 anchor ends on row 4")
      eq(comments.view(single).end_line, 5, "5-5 resolves to line 5")

      local last = add(cr, buf, { start_line = 6, end_line = 6, text = "last" })
      eq(comments.view(last).end_line, 6, "6-6 resolves to the last line")

      -- A comment on line 1 keeps a visible callout by drawing it below the anchor.
      local first = add(cr, buf, { start_line = 1, end_line = 1, text = "top" })
      local d = details(first)
      eq(d.virt_lines_above, false, "line-1 callout drawn below instead of above")
      ok(type(d.virt_lines) == "table" and #d.virt_lines == 1, "line-1 callout has one virtual line")
      contains(d.virt_lines[1][2][1] or "", "💬 top", "line-1 callout keeps its text")
    end)
    if not okbody then
      error(err, 0)
    end
  end)

  case("15 selection block: path+range fence, exact lines, cols, clipboard write", function(cr)
    local dir = repo("review")
    enter(dir)
    write_file(dir .. "/sel_block.lua", { "line one", "0123456789abcdef", "line three", "line four", "```" })
    local buf = open(dir .. "/sel_block.lua")
    vim.bo[buf].filetype = "lua"

    local okbody, err = pcall(function()
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      local text, loc = cr.build_selection()
      eq(text, "sel_block.lua:2\n```lua\n0123456789abcdef\n```", "current line block")
      eq(loc, "sel_block.lua:2", "current line location")

      local text2 = cr.build_selection({ start_line = 2, end_line = 3 })
      eq(text2, "sel_block.lua:2-3\n```lua\n0123456789abcdef\nline three\n```", "line range block")

      local text3, loc3 = cr.build_selection({ start_line = 2, end_line = 2, cols = { 6, 9 } })
      eq(text3, "sel_block.lua:2:7-9\n```lua\n678\n```", "charwise cols block")
      eq(loc3, "sel_block.lua:2:7-9", "charwise cols location")

      -- A selected literal ``` must not terminate the fence early.
      local text4 = cr.build_selection({ start_line = 5, end_line = 5 })
      eq(text4, "sel_block.lua:5\n````lua\n```\n````", "fence outgrows embedded backticks")

      fake_clipboard()
      local calls, okc, errc = with_notify_spy(function()
        return cr.copy_selection({ start_line = 2, end_line = 3 })
      end)
      eq(okc, true, "copy_selection ok")
      eq(errc, nil, "copy_selection error")
      eq(reg_text("+"), text2, "register content")
      contains(joined(calls), "copied sel_block.lua:2-3", "success notification")

      -- Which-key reads these maps to show the action next to `<leader>ac`.
      local leader = vim.g.mapleader or "\\"
      ok(vim.fn.maparg(leader .. "as", "x") ~= "", "visual selection map")
      ok(vim.fn.maparg(leader .. "as", "n") ~= "", "normal selection map")

      no_clipboard()
      local calls2, okn, errn = with_notify_spy(function()
        return cr.copy_selection({ start_line = 2, end_line = 3 })
      end)
      eq(okn, false, "copy_selection without provider")
      eq(errn, "no-provider", "copy_selection error reason")
      contains(joined(calls2), "clipboard provider", "missing-provider warning")
      absent(joined(calls2), "copied", "no success notification")
      contains(joined(calls2), "sel_block.lua:2-3", "warning includes the text")
    end)
    if not okbody then
      error(err, 0)
    end
  end)

  case("16 comment() prompts in a markdown float and saves multi-line text", function(cr)
    local dir = repo("review")
    enter(dir)
    write_file(dir .. "/float.lua", { "one", "two", "three" })
    open(dir .. "/float.lua")
    vim.api.nvim_win_set_cursor(0, { 2, 0 })

    local ui = require("clipreview.ui")
    local guard = ui.edit_multiline
    ui.edit_multiline = S.original_edit_multiline
    local okbody, err = pcall(function()
      local main_win = vim.api.nvim_get_current_win()
      eq(cr.comment({}), nil, "comment() returns nil while the editor is open")
      local win = vim.api.nvim_get_current_win()
      ok(win ~= main_win, "comment() opened a float window")
      local fbuf = vim.api.nvim_win_get_buf(win)
      eq(vim.bo[fbuf].filetype, "markdown", "comment editor filetype")

      vim.api.nvim_buf_set_lines(fbuf, 0, -1, false, { "multi", "line" })
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-s>", true, false, true), "x", false)
      vim.wait(500, function()
        return #cr.list() == 1
      end)
      local saved = cr.list()[1]
      ok(saved ~= nil, "comment saved from the float")
      eq(saved.text, "multi\nline", "multi-line comment text")
      eq(saved.start_line, 2, "comment anchored to the cursor line")
      eq(vim.api.nvim_win_is_valid(win), false, "float closed after saving")
    end)
    ui.edit_multiline = guard
    if not okbody then
      error(err, 0)
    end
  end)
end
