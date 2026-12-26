-- Rex config. Keys are Rex's defaults, plus the few below that Rex has no
-- default key for.
--
-- Appearance (font, theme, padding, cursor, Option-as-Alt) is not set here:
-- Rex keeps it in the app's Settings, not in init.lua.

-- Pane focus and move (vim keys) ---------------------------------------------
-- Rex's defaults stay on the arrows: alt+cmd+arrows focus, alt+shift+cmd+arrows
-- move. These add h/j/k/l on ctrl+cmd, which nothing else uses (alt+cmd+h is
-- Hide Others, cmd+h hides Rex, cmd+k is the session switcher).
rex.bind("ctrl+cmd+h", "pane.focus.left")
rex.bind("ctrl+cmd+j", "pane.focus.down")
rex.bind("ctrl+cmd+k", "pane.focus.up")
rex.bind("ctrl+cmd+l", "pane.focus.right")

rex.bind("ctrl+shift+cmd+h", "pane.move.left")
rex.bind("ctrl+shift+cmd+j", "pane.move.down")
rex.bind("ctrl+shift+cmd+k", "pane.move.up")
rex.bind("ctrl+shift+cmd+l", "pane.move.right")

-- Pane size -------------------------------------------------------------------
-- cmux default: resize-pane-left/down/up/right = ctrl+shift+h/j/k/l
rex.bind("ctrl+shift+h", "pane.resize", { direction = "left" })
rex.bind("ctrl+shift+j", "pane.resize", { direction = "down" })
rex.bind("ctrl+shift+k", "pane.resize", { direction = "up" })
rex.bind("ctrl+shift+l", "pane.resize", { direction = "right" })

-- cmux default: equalizeSplits = ctrl+cmd+shift+=
rex.bind("ctrl+shift+cmd+=", "pane.balance")

-- Sessions (cmux workspaces) -------------------------------------------------
-- cmux default: nextSidebarTab/prevSidebarTab = ctrl+cmd+] / ctrl+cmd+[
rex.bind("ctrl+cmd+]", "session.next")
rex.bind("ctrl+cmd+[", "session.previous")

-- cmux default: renameWorkspace = cmd+shift+r
rex.bind("shift+cmd+r", "session.rename")

-- Tab picker -----------------------------------------------------------------
-- cmd+k picks a session; shift+cmd+k picks a tab of the current session. Rex
-- has no built-in tab picker, so this lists the session's tabs in a palette.
local term = "com.superlogical.terminal"

local function must(value, err)
  if value == nil then error(err, 0) end
  return value
end

local function session_view(session_id)
  local view = must(rex.call("session.view", { session_id = session_id }))
  view.windows = view.windows or {}
  return view
end

-- A window's panes in layout order: the tiled ones, all of them, and all by ID.
local function window_panes(w)
  local tiled, all, by_id = {}, {}, {}
  for _, layer in ipairs(w.layers) do
    for _, b in ipairs(layer.blocks) do
      if layer.kind == "tiled" then tiled[#tiled + 1] = b end
      all[#all + 1], by_id[b.block_id] = b, b
    end
  end
  return tiled, all, by_id
end

-- What to call a pane: its own label if it was given one, else its title.
local function pane_info(b)
  local id = { block_id = b.block_id }
  local proc = rex.block.call(term, "process", id) or {}
  local fg = proc.foreground or {}
  local name = (fg.argv0 or fg.name or ""):gsub("^%-", ""):match("[^/]*$")
  local dir = fg.cwd or ""
  if proc.home and dir:sub(1, #proc.home) == proc.home then
    dir = "~" .. dir:sub(#proc.home + 1)
  end
  local title = b.label
  if title == b.flavor:match("[^.]*$") then
    title = (rex.block.call(term, "title", id) or {}).title or name
  end
  return { title = title, subtitle = name .. "  " .. dir }
end

local function focused_pane(w)
  local _, _, by_id = window_panes(w)
  local b = by_id[w.focused_block_id]
  if b then return pane_info(b) end
end

-- An unnamed tab goes by what its focused pane is called. info is that pane's,
-- if the caller already has it.
local function tab_title(w, info)
  return w.label:match("^Window %x+$") and (info or focused_pane(w)).title or w.label
end

local function tab_items(session_id)
  local view = session_view(session_id)
  local items = {}
  for i, w in ipairs(view.windows) do
    local info = focused_pane(w)
    items[#items + 1] = {
      id       = w.window_id,
      title    = tab_title(w, info),
      subtitle = info.subtitle,
      icon     = "terminal",
      detail   = w.window_id == view.active_window_id and i .. " · current" or tostring(i),
    }
  end
  return items
end

rex.action{
  name  = "tab_picker",
  title = "Go to Tab…",
  run   = function(ctx, args)
    local id = rex.ui.pick{
      title       = "Go to tab",
      placeholder = "Filter tabs",
      items       = tab_items(ctx.session_id),
    }
    if id == nil then return end
    rex.client.queue("session.select", { session_id = ctx.session_id, window_id = id })
  end,
}
rex.bind("shift+cmd+k", "tab_picker")

-- Panes ----------------------------------------------------------------------
-- Two pickers for rearranging panes by touch, made for the unfolded iPhone Duo.
-- move_panes takes any number of the session's panes to a tab or a session;
-- arrange_panes lays out the current tab from a template. With arguments they
-- don't ask, so scripts can use them.

-- Deals panes into slots that hold counts[i] panes each, in order. main goes to
-- main_slot, if the layout has one.
local function deal(ids, counts, main, main_slot)
  local rest = {}
  for _, id in ipairs(ids) do
    if not (main_slot and id == main) then rest[#rest + 1] = id end
  end
  local slots, n = {}, 0
  for i, count in ipairs(counts) do
    if i == main_slot then
      slots[i] = { main }
    else
      slots[i] = { unpack(rest, n + 1, n + count) }
      n = n + count
    end
  end
  return slots
end

-- Puts the slots next to each other, sized by weight, and stacks the panes of
-- a slot evenly across it. Every pane ends up placed relative to the first
-- one, so whatever layout they had before is gone.
local function lay_out(session_id, direction, weights, slots)
  local function put(id, anchor, dir, anchor_share)
    must(rex.call("session.move_block", {
      session_id = session_id, block_id = id, anchor_block_id = anchor,
      direction = dir, ratio = anchor_share,
    }))
  end
  local left = 0
  for _, weight in ipairs(weights) do left = left + weight end
  for i = 2, #slots do
    put(slots[i][1], slots[i - 1][1], direction, weights[i - 1] / left)
    left = left - weights[i - 1]
  end
  local across = direction == "horizontal" and "vertical" or "horizontal"
  for _, slot in ipairs(slots) do
    for i = 2, #slot do
      put(slot[i], slot[i - 1], across, 1 / (#slot - i + 2))
    end
  end
end

-- Moves panes into a new tab. Rex can't open a tab on existing panes, so the
-- tab starts with a placeholder.
local function new_tab(session_id, ids)
  local w = must(rex.call("session.new_window", {
    session_id = session_id,
    focus      = false,
    layout     = rex.layout.block{ flavor = term .. ".shell", options = { command = { "cat" } } },
  }))
  local placeholder = w.block_ids[1]
  must(rex.call("session.move_block", {
    session_id = session_id, block_id = ids[1], anchor_block_id = placeholder,
  }))
  must(rex.call("block.close", { session_id = session_id, block_id = placeholder }))
  if #ids > 1 then
    local half = math.floor(#ids / 2)
    lay_out(session_id, "horizontal", { 1, 1 }, deal(ids, { half, #ids - half }))
  end
  return w.window_id
end

local function pane_items(view, current)
  local items = {}
  for _, w in ipairs(view.windows) do
    local tab = tab_title(w)
    local _, all = window_panes(w)
    for _, b in ipairs(all) do
      local info = pane_info(b)
      items[#items + 1] = {
        id       = b.block_id,
        title    = info.title,
        subtitle = info.subtitle,
        icon     = "terminal",
        detail   = tab,
        selected = b.block_id == current,
      }
    end
  end
  return items
end

-- How the picked panes sit in a window: which of them aren't in it, and whether
-- they are all it has.
local function picked_in(w, picked)
  local _, all, by_id = window_panes(w)
  local missing = {}
  for _, id in ipairs(picked) do
    if not by_id[id] then missing[#missing + 1] = id end
  end
  return missing, #missing == 0 and #picked == #all
end

local function destination_items(view, picked)
  local items, whole_tab = {}, false
  for i, w in ipairs(view.windows) do
    local missing, whole = picked_in(w, picked)
    whole_tab = whole_tab or whole
    if #missing > 0 then
      items[#items + 1] = {
        id = w.window_id, title = tab_title(w),
        subtitle = "Tab " .. i, icon = "terminal",
      }
    end
  end
  if not whole_tab then
    table.insert(items, 1, { id = "new_tab", title = "New Tab", icon = "plus" })
  end
  if #picked == 2 then
    items[#items + 1] = { id = "swap", title = "Swap Their Places", icon = "link" }
  end
  items[#items + 1] = { id = "new_session", title = "New Session…", icon = "plus" }
  for _, s in ipairs(must(rex.call("session.list")).sessions) do
    if s.session_id ~= view.session_id then
      items[#items + 1] = {
        id = s.session_id, title = s.label,
        subtitle = "Session, as a new tab", icon = "folder",
      }
    end
  end
  return items
end

rex.action{
  name     = "move_panes",
  title    = "Move Panes…",
  keywords = "several multiple merge join tab session swap",
  args     = { panes = "array?", to = "string?", name = "string?" },
  run      = function(ctx, args)
    local session_id = ctx.session_id
    local view = session_view(session_id)
    local picked = args.panes or rex.ui.pick{
      title       = "Move panes",
      placeholder = "Filter panes",
      multiple    = true,
      confirm     = "Next",
      items       = pane_items(view, ctx.block_id),
    }
    if picked == nil or #picked == 0 then return end
    local to = args.to or rex.ui.pick{
      title       = #picked == 1 and "Move pane to" or "Move " .. #picked .. " panes to",
      placeholder = "Filter tabs and sessions",
      items       = destination_items(view, picked),
    }
    if to == nil then return end
    if to == "swap" then
      must(rex.call("session.swap_blocks", {
        session_id = session_id, block_id = picked[1], other_block_id = picked[2],
      }))
      return
    end
    local name = args.name
    if to == "new_session" and name == nil then
      name = rex.ui.input{ title = "New session", placeholder = "Name", confirm = "Create session" }
      if name == nil then return end
    end

    -- The questions can stay open for minutes, so look at the panes again.
    view = session_view(session_id)
    local window_id, target, moving
    local found = 0
    for _, w in ipairs(view.windows) do
      local missing, whole = picked_in(w, picked)
      found = found + #picked - #missing
      if whole then window_id = w.window_id end
      if w.window_id == to then target, moving = w, missing end
    end
    if found < #picked then error("one of those panes has closed", 0) end
    if to:match("^window:") then
      if target == nil then error("that tab is gone", 0) end
      if #moving > 0 then
        local tiled, all = window_panes(target)
        local anchor = (tiled[#tiled] or all[#all]).block_id
        lay_out(session_id, "horizontal", { 1, 1 }, { { anchor }, moving })
        -- Taking focus also ends a zoom that would hide the new panes.
        must(rex.call("session.focus_block", { session_id = session_id, block_id = moving[1] }))
      end
      window_id = to
    elseif to == "new_tab" then
      window_id = window_id or new_tab(session_id, picked)
    else
      if to == "new_session" then
        to = must(rex.call("session.create", { label = name })).session_id
      end
      must(rex.call("session.attach", { session_id = to }))
      window_id = window_id or new_tab(session_id, picked)
      must(rex.call("session.transfer_window", {
        session_id = session_id, window_id = window_id, to_session_id = to, focus = true,
      }))
      -- Leave the old session on the tab it was on, if that tab is still there.
      for _, w in ipairs(session_view(session_id).windows) do
        if w.window_id == view.active_window_id then
          must(rex.call("session.focus_window", { session_id = session_id, window_id = w.window_id }))
        end
      end
      session_id = to
    end
    -- This raises an error in a script when no app is connected to follow along.
    pcall(rex.client.queue, "session.select", { session_id = session_id, window_id = window_id })
  end,
}
rex.bind("ctrl+shift+m", "move_panes")

-- The layouts for n panes. "Columns 1+2" is one pane, then two stacked, in equal
-- columns; the current pane goes to the slot for one pane if there is only one
-- such slot. The others give the current pane two thirds and stack the rest.
local function templates(n)
  local list = {}
  if n < 2 then return list end
  local function counted(name, direction, counts)
    local weights, single, singles = {}, nil, 0
    for i, count in ipairs(counts) do
      weights[i] = 1
      if count == 1 then single, singles = i, singles + 1 end
    end
    list[#list + 1] = {
      id = name .. " " .. table.concat(counts, "+"), direction = direction,
      weights = weights, counts = counts, main_slot = singles == 1 and single or nil,
    }
  end
  local function all(name, direction, first, last)
    for a = 1, n - 1 do counted(name, direction, { a, n - a }) end
    for a = 1, n - 2 do
      for b = 1, n - a - 1 do counted(name, direction, { a, b, n - a - b }) end
    end
    list[#list + 1] = {
      id = "Current pane ⅔ " .. first, direction = direction,
      weights = { 2, 1 }, counts = { 1, n - 1 }, main_slot = 1,
    }
    list[#list + 1] = {
      id = "Current pane ⅔ " .. last, direction = direction,
      weights = { 1, 2 }, counts = { n - 1, 1 }, main_slot = 2,
    }
  end
  all("Columns", "horizontal", "left", "right")
  all("Rows", "vertical", "top", "bottom")
  return list
end

-- The tiled panes of the tab that holds block_id, and which one is the main
-- one: block_id, unless it floats.
local function tab_panes(session_id, block_id)
  for _, w in ipairs(session_view(session_id).windows) do
    local tiled, _, by_id = window_panes(w)
    if by_id[block_id] then
      local ids, main = {}, nil
      for i, b in ipairs(tiled) do
        ids[i] = b.block_id
        if b.block_id == block_id then main = block_id end
      end
      return tiled, ids, main or ids[1], w
    end
  end
  error("that pane is gone", 0)
end

local function template_items(session_id, block_id)
  local tiled, ids, main = tab_panes(session_id, block_id)
  if #ids < 2 then error("this tab has only one pane", 0) end
  local titles = {}
  for _, b in ipairs(tiled) do
    local title = pane_info(b).title
    local head = title:match("^" .. (".[\128-\191]*"):rep(16))
    titles[b.block_id] = head and #head < #title and head .. "…" or title
  end
  local items = {}
  for _, t in ipairs(templates(#ids)) do
    local parts = {}
    for i, slot in ipairs(deal(ids, t.counts, main, t.main_slot)) do
      local names = {}
      for j, id in ipairs(slot) do names[j] = titles[id] end
      parts[i] = table.concat(names, " + ")
    end
    items[#items + 1] = { id = t.id, subtitle = table.concat(parts, "  |  ") }
  end
  return items
end

rex.action{
  name     = "arrange_panes",
  title    = "Arrange Panes…",
  keywords = "layout template columns rows resize split",
  args     = { template = "string?" },
  run      = function(ctx, args)
    local template = args.template or rex.ui.pick{
      title       = "Arrange panes",
      placeholder = "Filter layouts",
      items       = template_items(ctx.session_id, ctx.block_id),
    }
    if template == nil then return end
    local _, ids, main, w = tab_panes(ctx.session_id, ctx.block_id)
    local layout
    for _, t in ipairs(templates(#ids)) do
      if t.id == template then layout = t end
    end
    if layout == nil then error(template .. " doesn't fit " .. #ids .. " panes", 0) end
    local zoomed = w.tiled_zoomed_block_id or w.zoomed_block_id
    if zoomed then
      -- Unzooming a pane focuses it, so give the focus back.
      must(rex.call("session.zoom_block", { session_id = ctx.session_id, block_id = zoomed, zoom = false }))
      must(rex.call("session.focus_block", { session_id = ctx.session_id, block_id = w.focused_block_id }))
    end
    lay_out(ctx.session_id, layout.direction, layout.weights, deal(ids, layout.counts, main, layout.main_slot))
  end,
}
rex.bind("ctrl+shift+a", "arrange_panes")

-- Session order --------------------------------------------------------------
-- Rex for iOS can't reorder sessions, so this asks which ones to move and where.
-- The first list then comes back in the new order, until it is closed.
rex.action{
  name     = "move_session",
  title    = "Move Session…",
  keywords = "reorder order sort top up down",
  run      = function(ctx, args)
    while true do
      local sessions, items = must(rex.call("session.list")).sessions, {}
      for i, s in ipairs(sessions) do
        local current = s.session_id == ctx.session_id
        items[i] = {
          id = s.session_id, title = s.label, icon = "folder",
          detail = current and i .. " · current" or tostring(i), selected = current,
        }
      end
      local picked = rex.ui.pick{
        title       = "Move session",
        placeholder = "Filter sessions",
        multiple    = true,
        confirm     = "Next",
        items       = items,
      }
      if picked == nil or #picked == 0 then return end
      local moving = {}
      for _, id in ipairs(picked) do moving[id] = true end

      -- Every place but the one they have now, if they are next to each other.
      local places = { { id = "top", title = "Top", icon = "plus" } }
      local name, first, last
      for i, s in ipairs(sessions) do
        if moving[s.session_id] then
          name, first, last = s.label, first or i, i
        else
          places[#places + 1] = { id = s.session_id, title = "After " .. s.label, icon = "folder" }
        end
      end
      if last - first < #picked then table.remove(places, first) end
      local after = rex.ui.pick{
        title       = "Move " .. (#picked == 1 and name or #picked .. " sessions") .. " to",
        placeholder = "Filter sessions",
        items       = places,
      }
      if after == nil then return end

      -- The questions can stay open for minutes, so look at the order again.
      local before
      local passed, found = after == "top", 0
      for _, s in ipairs(must(rex.call("session.list")).sessions) do
        if moving[s.session_id] then
          found = found + 1
        elseif passed then
          before = before or s.session_id
        else
          passed = s.session_id == after
        end
      end
      if not passed or found < #picked then error("one of those sessions has closed", 0) end
      for _, id in ipairs(picked) do
        must(rex.call("session.attach", { session_id = id }))
        must(rex.call("session.move", { session_id = id, before_session_id = before }))
      end
    end
  end,
}

-- Last session ---------------------------------------------------------------
-- Toggles between the two sessions used most recently. The server keeps a
-- focus history; this steps back to the last place focused in another session
-- and shows it. The history is per account, so the phone and scripts count.
local function last_session_target(session_id)
  local r, err = rex.call("focus_history.reverse", { not_session_id = session_id })
  if r == nil then error(err, 0) end
  return r
end

rex.action{
  name  = "last_session",
  title = "Go to Last Session",
  run   = function(ctx, args)
    local r = last_session_target(ctx.session_id)
    if not r.reversed then return end
    rex.client.queue("session.select", { session_id = r.session_id, window_id = r.window_id })
  end,
}
rex.bind("alt+`", "last_session")

-- Copy hints -----------------------------------------------------------------
-- cmd+shift+x runs the term-hints overlay here, because only Rex knows which
-- pane is focused; skhd handles the label keys and Esc while the labels are up.
-- Anywhere but the Mac app (the phone has no skhd) the same texts are listed
-- in the palette instead, and the one picked is copied there by OSC 52.
local term_hints = os.getenv("HOME") .. "/.local/bin/term-hints"

rex.action{
  name  = "copy_hints",
  title = "Show Copy Hints",
  run   = function(ctx, args)
    local info = ((rex.call("client.inspect", { client_id = ctx.client_id }) or {}).client or {}).info or {}
    if info.kind == "app" and info.platform == "macos" then
      rex.exec.start({ term_hints, "show", ctx.block_id, ctx.session_id }, { detach = true })
      return
    end
    local r = rex.exec({ term_hints, "list", ctx.block_id })
    local items = r and r.ok and rex.json.decode(r.stdout) or {}
    if #items == 0 then return end
    local text = rex.ui.pick{ title = "Copy from screen", placeholder = "Filter", items = items }
    if text == nil then return end
    rex.exec({ term_hints, "copy", ctx.block_id, ctx.session_id, text })
  end,
}
rex.bind("shift+cmd+x", "copy_hints")
