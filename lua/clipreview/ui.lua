-- Multi-line float editor for comment text.
local M = {}

local MIN_EDIT_HEIGHT = 8
local MAX_EDIT_HEIGHT = 16
local MIN_EDIT_WIDTH = 60

---Exact text of a scratch buffer; nil only when the buffer is unreadable.
---@param buf integer
---@return string|nil text
local function buffer_text(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return nil
  end
  local ok, lines = pcall(vim.api.nvim_buf_get_lines, buf, 0, -1, false)
  if not ok then
    return nil
  end
  return table.concat(lines, "\n")
end

---Keep diagnostics (LSP, linters) quiet inside the scratch comment buffer.
---@param buf integer
local function disable_diagnostics(buf)
  if not vim.diagnostic then
    return
  end
  if type(vim.diagnostic.enable) == "function" then
    pcall(vim.diagnostic.enable, false, { bufnr = buf })
  elseif type(vim.diagnostic.disable) == "function" then
    pcall(vim.diagnostic.disable, buf)
  end
end

---Delete a float buffer and its window without raising on the second close.
---@param win integer|nil
---@param buf integer|nil
local function destroy(win, buf)
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  if buf and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
end

---@param lines string[]
---@return integer width, integer height
local function editor_size(lines)
  local text_width = 20
  for _, line in ipairs(lines) do
    text_width = math.max(text_width, vim.fn.strdisplaywidth(line))
  end
  local max_width = math.max(vim.o.columns - 6, 20)
  local width = math.max(math.min(math.max(text_width + 4, MIN_EDIT_WIDTH), max_width), 20)
  local max_height = math.max(math.min(MAX_EDIT_HEIGHT, vim.o.lines - 6), 1)
  local height = math.max(math.min(math.max(#lines, MIN_EDIT_HEIGHT), max_height), 1)
  return width, height
end

---@param initial string
---@param cb fun(text: string|nil)
---@param created { win: integer|nil, buf: integer|nil }
---@param start_insert boolean
local function open_editor(initial, cb, created, start_insert)
  local lines = vim.split(initial, "\n", { plain = true })
  if #lines == 0 then
    lines = { "" }
  end

  local buf = vim.api.nvim_create_buf(false, true)
  created.buf = buf
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "markdown"
  disable_diagnostics(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)

  local width, height = editor_size(lines)
  local config = {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(math.floor((vim.o.lines - height) / 2) - 1, 0),
    col = math.max(math.floor((vim.o.columns - width) / 2), 0),
    style = "minimal",
    border = "rounded",
    title = " Comment ",
    title_pos = "center",
    footer = " <C-s> save  <Esc> cancel ",
    footer_pos = "center",
  }

  local win = vim.api.nvim_open_win(buf, true, config)
  created.win = win
  vim.wo[win].wrap = true
  vim.wo[win].cursorline = true
  vim.api.nvim_win_set_cursor(win, { #lines, #lines[#lines] })
  if start_insert then
    vim.cmd("startinsert!")
  else
    vim.cmd("stopinsert")
  end

  local state = { closed = false, au = nil }

  ---@param save boolean
  local function finish(save)
    if state.closed then
      return
    end
    state.closed = true
    local text = save and buffer_text(buf) or nil
    local au = state.au
    state.au = nil
    if au then
      pcall(vim.api.nvim_del_autocmd, au)
    end
    -- Leave insert mode before returning to the source window.
    pcall(vim.cmd, "stopinsert")
    destroy(win, buf)
    vim.schedule(function()
      cb(text)
    end)
  end

  state.au = vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      finish(false)
    end,
  })

  local function map(mode, lhs, fn, desc)
    vim.keymap.set(mode, lhs, fn, { buffer = buf, nowait = true, silent = true, desc = desc })
  end
  map({ "n", "i" }, "<C-s>", function()
    finish(true)
  end, "clipreview: save comment")
  map("n", "<Esc>", function()
    finish(false)
  end, "clipreview: cancel comment")
  map("n", "q", function()
    finish(false)
  end, "clipreview: cancel comment")
end

---Multi-line comment editor in a centered float scratch buffer.
---The editor opens in insert mode at the end of the current text unless
---`opts.insert = false`, in which case it opens in normal mode.
---`<C-s>` saves and calls `cb(text)`, `<q>`/`<Esc>` cancel and call `cb(nil)`.
---@param initial string
---@param cb fun(text: string|nil)
---@param opts { insert: boolean|nil }|nil
function M.edit_multiline(initial, cb, opts)
  opts = opts or {}
  local start_insert = opts.insert ~= false
  local settled = false

  ---Callback exactly once, whichever path closes the editor.
  ---@param text string|nil
  local function settle(text)
    if settled then
      return
    end
    settled = true
    cb(text)
  end

  local created = { win = nil, buf = nil }
  local ok, err = pcall(open_editor, initial or "", settle, created, start_insert)
  if ok then
    return
  end
  destroy(created.win, created.buf)
  vim.notify("clipreview: cannot open the comment editor: " .. tostring(err), vim.log.levels.ERROR)
  settle(nil)
end

return M
