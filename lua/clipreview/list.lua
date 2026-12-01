-- Comment list UI via snacks.picker (vim.ui.select fallback).
local M = {}

---@param view table
---@return string
local function span_of(view)
  if view.start_line == view.end_line then
    return tostring(view.start_line)
  end
  return view.start_line .. "-" .. view.end_line
end

---@param view table
---@return string
local function first_line(view)
  return (view.text:gsub("\n.*$", ""))
end

---@return table[] { id, file, pos, path, span, first_line, text }
local function items()
  local out = {}
  for _, view in ipairs(require("clipreview").list()) do
    local span = span_of(view)
    local first = first_line(view)
    out[#out + 1] = {
      id = view.id,
      file = view.abs_path,
      pos = { view.start_line, 0 },
      path = view.file,
      span = span,
      first_line = first,
      text = string.format("%s:%s  %s", view.file, span, first),
    }
  end
  return out
end

---@param id integer
---@return table|nil
local function view_of(id)
  return require("clipreview.comments").view(id)
end

---Show the commented location in the current window.
---@param view table
local function reveal(view)
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  if
    view.bufnr
    and view.bufnr > 0
    and vim.api.nvim_buf_is_valid(view.bufnr)
    and vim.api.nvim_buf_is_loaded(view.bufnr)
  then
    if buf ~= view.bufnr then
      local ok = pcall(vim.api.nvim_win_set_buf, win, view.bufnr)
      if not ok then
        pcall(vim.cmd.edit, { args = { view.file } })
      end
    end
  else
    pcall(vim.cmd.edit, { args = { view.file } })
  end
  local count = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(win))
  pcall(vim.api.nvim_win_set_cursor, win, { math.max(1, math.min(view.start_line, count)), 0 })
end

---Jump to the comment target, then open the float editor on its text.
---@param id integer
local function edit(id)
  local view = view_of(id)
  if not view then
    vim.notify("clipreview: comment no longer exists", vim.log.levels.WARN)
    return
  end
  reveal(view)
  require("clipreview.ui").edit_multiline(view.text, function(text)
    if text ~= nil then
      require("clipreview").edit(id, text)
    end
  end, { insert = false })
end

---@return table|nil snacks.picker
local function snacks_picker()
  local ok, Snacks = pcall(require, "snacks")
  if not ok or type(Snacks) ~= "table" then
    return nil
  end
  local okp, picker = pcall(function()
    return Snacks.picker
  end)
  if not okp or type(picker) ~= "table" then
    return nil
  end
  return picker
end

---Fallback list when snacks.picker is unavailable or `list_ui = "ui.select"`.
---@param list table[]
local function select_ui(list)
  if #vim.api.nvim_list_uis() == 0 then
    vim.notify("clipreview: comment list needs a UI", vim.log.levels.WARN)
    return
  end
  local ok = pcall(vim.ui.select, list, {
    prompt = "clipreview comments",
    format_item = function(item)
      return item.text
    end,
  }, function(choice)
    if choice then
      edit(choice.id)
    end
  end)
  if not ok then
    vim.notify("clipreview: cannot show the comment list", vim.log.levels.ERROR)
  end
end

---@param picker table snacks.picker
---@param list table[]
local function open_picker(picker, list)
  local cr = require("clipreview")
  picker.pick({
    title = "clipreview",
    items = list,
    format = function(item)
      return {
        { item.path, "SnacksPickerFile" },
        { ":" .. item.span, "SnacksPickerFile" },
        { "  " .. item.first_line, "SnacksPickerComment" },
      }
    end,
    confirm = function(p, item)
      item = item or p:current()
      if not item then
        return
      end
      local id = item.id
      p:close()
      -- Let snacks finish tearing its layout down before reusing the window.
      vim.schedule(function()
        edit(id)
      end)
    end,
    actions = {
      delete = function(p, item)
        item = item or p:current()
        if not item or not cr.delete(item.id) then
          return
        end
        local rest = items()
        if #rest == 0 then
          p:close()
          return
        end
        p.opts.items = rest
        p:refresh()
      end,
    },
    win = {
      list = {
        keys = {
          ["d"] = { "delete", mode = "n" },
          ["<Del>"] = { "delete", mode = "n" },
        },
      },
    },
  })
end

function M.open()
  local list = items()
  if #list == 0 then
    vim.notify("clipreview: no comments", vim.log.levels.INFO)
    return
  end

  local config = require("clipreview.config").config
  if config.list_ui ~= "ui.select" then
    local picker = snacks_picker()
    if picker then
      local ok, err = pcall(open_picker, picker, list)
      if ok then
        return
      end
      vim.notify("clipreview: snacks.picker failed: " .. tostring(err), vim.log.levels.WARN)
    end
  end
  select_ui(list)
end

return M
