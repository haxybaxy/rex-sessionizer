-- Checks the picker option against the fake rex in fake_rex.lua: what the
-- native picker, the default, lists in the palette, what it does with each
-- answer, and when it uses the fzf float instead. Needs only Lua 5.1 (or
-- LuaJIT):
--
--   luajit test/native_test.lua

local here = (debug.getinfo(1, "S").source or ""):gsub("^@", ""):match("^(.*)/[^/]*$") or "."
package.path = here .. "/?.lua;" .. package.path

local t = require("helper")
local fake = require("fake_rex").install()

local HOME = "/home/me"
local WORK = HOME .. "/work"
local SCRIPT = "/opt/sessionizer/sessionizer.sh"
local APP, API, API_FE = WORK .. "/app", WORK .. "/api", WORK .. "/api/api-fe"

-- What sessionizer.sh --list prints. A test changes a field to change it.
local listing

local function answer_command(argv)
  if argv[1] ~= SCRIPT then
    return { ok = false, code = 1, stdout = "", stderr = "unexpected command: " .. table.concat(argv, " ") }
  end
  if listing.fails then return { ok = false, code = 1, stdout = "", stderr = "find: boom\nmore" } end
  return { ok = true, code = 0, stdout = table.concat(listing.dirs, "\n") .. "\n", stderr = "" }
end

local function fresh(opts)
  fake:reset()
  fake.env.HOME = HOME
  fake.dirs = { [WORK] = true, [APP] = true, [API] = true, [API_FE] = true }
  fake.run = answer_command
  listing = { dirs = { API_FE, APP, API } }
  local options = { work_dir = "~/work", script = SCRIPT }
  for k, v in pairs(opts or {}) do options[k] = v end
  return t.load_plugin(options)
end

-- A key press in a session labelled label.
local function key_ctx(label)
  return { origin = "key", session_id = fake:add_session(label or "home") }
end

local function questions() return fake:calls_to("ui.pick") end
local function question() local q = questions(); return q[#q] and q[#q].args end
local function floats() return fake:calls_to("session.new_layer") end

-- The script arguments of the last float.
local function float_args()
  local layers = floats()
  local layer = layers[#layers]
  if not layer then return nil end
  local command, args = layer.args.layout.block.options.command, {}
  for i = 2, #command do args[#args + 1] = command[i] end
  return args
end

-- A field of each item of the last question, as a list.
local function item_field(field)
  local values = {}
  for i, item in ipairs(question().items) do values[i] = item[field] or "-" end
  return values
end

--------------------------------------------------------------------------------
t.section("the option")
--------------------------------------------------------------------------------

do
  local M = fresh{ picker = "fzf" }
  t.check("an unknown picker is ignored with a warning",
    M.options.picker == "native" and #fake:warnings() == 1 and fake:warnings()[1]:find("picker", 1, true),
    t.show(fake:warnings()))
end

do
  local M = fresh{ picker = "float" }
  local result = M.open(key_ctx("app"))
  t.check("float opens the fzf float without asking or listing",
    #questions() == 0 and #fake:commands() == 0 and result.layer_id
      and t.same_list(float_args(), { "--work-dir", WORK, "--current", "app" }), t.show(float_args() or {}))
end

do
  local M = fresh()
  M.open(key_ctx())
  t.check("asks in the palette by default, without opening a float",
    M.options.picker == "native" and #questions() == 1 and #floats() == 0)
end

--------------------------------------------------------------------------------
t.section("when Rex can't ask in the palette")
--------------------------------------------------------------------------------

do
  local M = fresh()
  rex.ui = nil
  M.open(key_ctx("app"))
  t.check("a Rex without rex.ui gets the fzf float, with a warning",
    t.same_list(float_args(), { "--work-dir", WORK, "--current", "app" }) and #fake:warnings() == 1,
    t.show(fake:warnings()))
end

do
  local M = fresh()
  local ctx = key_ctx()
  ctx.server = "devbox"
  M.open(ctx)
  t.check("a session on another host gets the float, without a warning or a listing here",
    #questions() == 0 and #floats() == 1 and #fake:commands() == 0 and #fake:warnings() == 0)
end

for _, why in ipairs{ "unsupported", "no_client" } do
  local M = fresh()
  fake:answer(nil, why)
  M.open(key_ctx())
  t.check(why .. " falls back to the fzf float",
    #floats() == 1 and #fake:warnings() == 1 and fake:warnings()[1]:find(why, 1, true), t.show(fake:warnings()))
end

do
  local M = fresh()
  fake:answer(nil, "busy")
  local err = t.error_of(M.open, key_ctx())
  t.check("busy is an error, with no float", err and err:find("already asking", 1, true) and #floats() == 0, err)
end

do
  local M = fresh()
  fake:answer(nil, "failed", "the prompt was too big")
  local err = t.error_of(M.open, key_ctx())
  t.check("failed is an error that says why", err and err:find("the prompt was too big", 1, true), err)
end

--------------------------------------------------------------------------------
t.section("the exclude option")
--------------------------------------------------------------------------------

do
  local M = fresh{ exclude = { "*.worktree", "old" } }
  M.open(key_ctx("app"))
  local cmd = fake:commands()[1]
  t.check("passes each pattern to the script",
    cmd and t.same_list(cmd.argv, { SCRIPT, "--work-dir", WORK, "--current", "app",
      "--exclude", "*.worktree", "--exclude", "old", "--list" }), cmd and t.show(cmd.argv))
end

do
  local M = fresh{ exclude = "*.worktree", picker = "float" }
  M.open(key_ctx("app"))
  t.check("takes a single pattern, and passes it to the float",
    t.same_list(float_args(), { "--work-dir", WORK, "--current", "app", "--exclude", "*.worktree" }),
    t.show(float_args() or {}))
end

do
  local M = fresh{ exclude = 42 }
  t.check("ignores a bad exclude with a warning",
    #M.options.exclude == 0 and #fake:warnings() == 1, t.show(fake:warnings()))
end

do
  local M = fresh{ exclude = { "old", 42, "*.worktree" } }
  t.check("ignores a bad pattern in the list with a warning, keeping the others",
    t.same_list(M.options.exclude, { "old", "*.worktree" }) and #fake:warnings() == 1, t.show(fake:warnings()))
end

--------------------------------------------------------------------------------
t.section("what the picker lists")
--------------------------------------------------------------------------------

do
  local M = fresh()
  fake:add_session("api")
  M.open(key_ctx("app"))
  local prompt = question()
  local cmd = fake:commands()[1]
  t.check("lists with sessionizer.sh --list for the current session",
    cmd and t.same_list(cmd.argv, { SCRIPT, "--work-dir", WORK, "--current", "app", "--list" }),
    cmd and t.show(cmd.argv))
  t.check("in the script's order, by absolute path",
    t.same_list(item_field("id"), { API_FE, APP, API }), t.show(item_field("id")))
  t.check("titled relative to work_dir",
    t.same_list(item_field("title"), { "api/api-fe", "app", "api" }), t.show(item_field("title")))
  t.check("marks the current project and the ones with a session",
    t.same_list(item_field("detail"), { "-", "current", "open" }), t.show(item_field("detail")))
  t.check("each with a folder, and no typed answers",
    t.same_list(item_field("icon"), { "folder", "folder", "folder" })
      and not prompt.allow_other and prompt.title == "Project")
end

do
  local M = fresh()
  listing.dirs = {}
  M.open(key_ctx())
  t.check("with nothing to list, says so",
    #question().items == 0 and question().placeholder == "Nothing under ~/work", question().placeholder)
end

do
  local M = fresh()
  listing.fails = true
  local err = t.error_of(M.open, key_ctx())
  t.check("a failing listing is an error with its first line, asked nothing",
    err and err:find("listing projects failed: find: boom", 1, true) and not err:find("more", 1, true)
      and #questions() == 0, err)
end

do
  local M = fresh()
  fake.dirs[WORK] = nil
  local err = t.error_of(M.open, key_ctx())
  t.check("a missing work_dir is an error, before listing",
    err and err:find("work_dir is not a directory: " .. WORK, 1, true) and #fake:commands() == 0, err)
end

--------------------------------------------------------------------------------
t.section("several work dirs")
--------------------------------------------------------------------------------

local CLIENTS = HOME .. "/clients"
local SITE = CLIENTS .. "/acme/site"

do
  local M = fresh{ work_dirs = { "~/work", { "~/clients/", depth = 1 } } }
  M.open(key_ctx("app"))
  local cmd = fake:commands()[1]
  t.check("work_dirs are normalised, each with its depth",
    #M.options.work_dirs == 2 and M.options.work_dirs[1].path == WORK and M.options.work_dirs[1].depth == 0
      and M.options.work_dirs[2].path == CLIENTS and M.options.work_dirs[2].depth == 1
      and M.options.work_dir == WORK and #fake:warnings() == 0, t.show(fake:warnings()))
  t.check("each is passed to the script, with --depth when it has one",
    cmd and t.same_list(cmd.argv, { SCRIPT, "--work-dir", WORK, "--work-dir", CLIENTS, "--depth", "1",
      "--current", "app", "--list" }), cmd and t.show(cmd.argv))
  t.check("titles show ~ paths when there are several",
    t.same_list(item_field("title"), { "~/work/api/api-fe", "~/work/app", "~/work/api" }), t.show(item_field("title")))
end

do
  local M = fresh{ work_dirs = { { path = "~/clients", depth = 1 } }, picker = "float" }
  M.open(key_ctx("app"))
  t.check("the float gets the same work dir arguments",
    t.same_list(float_args(), { "--work-dir", CLIENTS, "--depth", "1", "--current", "app" }), t.show(float_args() or {}))
end

do
  local M = fresh{ work_dirs = { "~/clients", "~/work" } }
  listing.dirs = {}
  M.open(key_ctx())
  t.check("a missing work dir is fine while another exists",
    question() and question().placeholder == "Nothing under ~/clients, ~/work", question() and question().placeholder)
end

do
  local M = fresh{ work_dirs = { "~/clients", "~/nowhere" } }
  local err = t.error_of(M.open, key_ctx())
  t.check("with none of them a directory, an error naming them",
    err and err:find("none of work_dirs is a directory: ~/clients, ~/nowhere", 1, true), err)
end

do
  local M = fresh{ work_dirs = { "~/work", { "~/clients", depth = -1 }, { depth = 2 }, 7 } }
  t.check("bad entries are ignored with a warning each",
    #M.options.work_dirs == 1 and M.options.work_dirs[1].path == WORK and #fake:warnings() == 3,
    t.show(fake:warnings()))
end

do
  local M = fresh{ work_dirs = { "~/clients", depth = 1 } }
  t.check("one entry given without its list is taken as the list",
    #M.options.work_dirs == 1 and M.options.work_dirs[1].path == CLIENTS and M.options.work_dirs[1].depth == 1)
end

do
  local M = fresh{ work_dirs = { "~/work", "~/clients", depth = 1 } }
  t.check("a depth beside several entries is ignored with a warning, keeping them all",
    #M.options.work_dirs == 2 and M.options.work_dirs[1].path == WORK and M.options.work_dirs[1].depth == 0
      and M.options.work_dirs[2].path == CLIENTS and M.options.work_dirs[2].depth == 0
      and #fake:warnings() == 1, t.show(fake:warnings()))
end

do
  local M = fresh{ work_dirs = { "~/clients", { "~/work", depth = 1 } } }
  fake.dirs[SITE] = true
  local result = M.go({ origin = "key", session_id = fake:add_session("home") }, "acme/site")
  t.check("sessionizer_go finds a relative name under any work dir", result.path == SITE, result.path)
end

--------------------------------------------------------------------------------
t.section("what a pick does")
--------------------------------------------------------------------------------

do
  local M = fresh()
  fake:answer(API_FE)
  local result = M.open(key_ctx("app"))
  local created = fake:session(result.session_id)
  t.check("a project without a session gets one, labelled after its directory",
    result.created and result.path == API_FE and created and created.label == "api-fe")
  t.check("and the app shows it, with no float and no Remote Control",
    t.same_list(fake:selected(), { result.session_id }) and #fake:calls_to("client.queue") == 1
      and #fake:calls_to("client.perform") == 0 and #floats() == 0, t.show(fake:selected()))
end

do
  local M = fresh()
  local existing = fake:add_session("api")
  fake:answer(API)
  local result = M.open(key_ctx("app"))
  t.check("a project with a session switches to it",
    not result.created and result.session_id == existing and #fake:calls_to("session.create") == 0
      and t.same_list(fake:selected(), { existing }))
end

do
  local M = fresh()
  local result = M.open(key_ctx())
  t.check("cancelling does nothing",
    result.cancelled and #floats() == 0 and #fake:selected() == 0 and #fake:calls_to("session.create") == 0)
end

do
  local M = fresh()
  local ctx = { origin = "cli", session_id = fake:add_session("home") }
  local app = fake:add_app({ ctx.session_id })
  fake:answer(APP)
  local result = M.open(ctx)
  local perform = fake:calls_to("client.perform")[1]
  t.check("run from the CLI, the switch goes through client.perform",
    perform and perform.args.client_id == app.client_id and t.same_list(fake:selected(), { result.session_id }))
end

--------------------------------------------------------------------------------
t.section("new tabs")
--------------------------------------------------------------------------------

local function new_windows() return fake:calls_to("session.new_window") end

do
  local M = fresh()
  local existing = fake:add_session("api")
  fake:answer(API)
  local ctx = key_ctx("app")
  local result = fake.actions.sessionizer_new_tab.run(ctx, {})
  local window, shown = new_windows()[1], fake:calls_to("client.queue")[1]
  t.check("a project with a session gets a new tab in its directory",
    #new_windows() == 1 and window.args.session_id == existing
      and window.args.layout.block.options.cwd == API and #fake:calls_to("session.create") == 0)
  t.check("and the app shows that tab",
    result.window_id and shown and shown.args.args.session_id == existing
      and shown.args.args.window_id == result.window_id)
  t.check("the palette says it's for a new tab", question().title == "New Tab in Project", question().title)
end

do
  local M = fresh()
  local ctx = { origin = "key", session_id = fake:add_session("app") }
  M.new_tab(ctx, APP)
  local order = {}
  for _, call in ipairs(fake.calls) do
    if call.name == "session.new_window" or call.name == "client.queue" then order[#order + 1] = call.name end
    if call.name == "exec" and call.args.argv[1] == "sleep" then order[#order + 1] = "sleep" end
  end
  t.check("the app gets a moment to learn about the tab before it's asked to show it",
    t.same_list(order, { "session.new_window", "sleep", "client.queue" }), t.show(order))
  t.check("run by the app, it doesn't attach", #fake:calls_to("session.attach") == 0)
end

do
  local M = fresh()
  local existing = fake:add_session("app")
  fake:add_app({ existing })
  fake.attached = {}
  local result = M.new_tab({ origin = "cli", session_id = existing }, APP)
  local perform = fake:calls_to("client.perform")[1]
  t.check("run from the CLI, it attaches to the session first",
    result.window_id and perform and perform.args.args.window_id == result.window_id)
end

do
  local M = fresh()
  fake:answer(APP)
  local result = M.new_tab(key_ctx())
  t.check("a project without a session gets one, with no second tab",
    result.created and #new_windows() == 0 and t.same_list(fake:selected(), { result.session_id }))
end

do
  local M = fresh()
  fake:add_session("app")
  M.new_tab(key_ctx(), "app")
  t.check("with a path, opens it without asking", #questions() == 0 and #new_windows() == 1)
end

do
  local M = fresh{ layout = function(name, path) return { name = name, path = path } end }
  fake:add_session("app")
  M.new_tab(key_ctx(), APP)
  local layout = new_windows()[1].args.layout
  t.check("a new tab uses the layout option", layout.name == "app" and layout.path == APP)
end

do
  local M = fresh()
  local result = M.new_tab(key_ctx())
  t.check("cancelling opens nothing", result.cancelled and #new_windows() == 0 and #fake:selected() == 0)
end

do
  local M = fresh()
  fake:answer(nil, "no_client")
  M.new_tab(key_ctx("app"))
  t.check("the float is told to open a new tab",
    t.same_list(float_args(), { "--work-dir", WORK, "--current", "app", "--new-tab" }), t.show(float_args() or {}))
end

--------------------------------------------------------------------------------
t.section("the home option")
--------------------------------------------------------------------------------

do
  local M = fresh{ home = true }
  fake.dirs[HOME] = true
  listing.dirs = { HOME, APP }
  fake:answer(HOME)
  local result = M.open(key_ctx("app"))
  t.check("asks the script for the home directory, and shows it as ~",
    t.same_list(fake:commands()[1].argv, { SCRIPT, "--work-dir", WORK, "--current", "app", "--home", "--list" })
      and question().items[1].title == "~", t.show(fake:commands()[1].argv))
  t.check("its session is labelled home", fake:session(result.session_id).label == "home")
  M.open(key_ctx("app"))
  t.check("and is marked open", question().items[1].detail == "open", question().items[1].detail)
  local again = M.new_tab(key_ctx("app"), "~")
  t.check("~ as a path finds the same session", again.session_id == result.session_id and again.window_id)
end

do
  local M = fresh()
  fake.dirs[HOME] = true
  local result = M.go(key_ctx("app"), HOME)
  t.check("without the option, home's session is labelled after its directory",
    fake:session(result.session_id).label == "me")
end

do
  local M = fresh{ home = "~" }
  t.check("a home that isn't true or false is ignored with a warning",
    M.options.home == false and #fake:warnings() == 1, t.show(fake:warnings()))
end

t.done()
