package.path = "./?.lua;" .. package.path

local lunet = require("lunet")
local sqlite3 = require("lunet.sqlite3")

local total = 0

local function check(name, condition)
    total = total + 1
    if not condition then error("FAIL: " .. name, 2) end
end

lunet.spawn(function()
    local db_path = ".tmp/sqlite3_test.db"

    -- open returns the (read-write, read-only) tuple
    local rw, ro, oerr = sqlite3.open({ path = db_path, create = "NORMAL" })
    check("open returns both handles", rw ~= nil and ro ~= nil and oerr == nil)

    -- writes go through the read-write handle
    local ins, ierr = sqlite3.exec(rw, "CREATE TABLE IF NOT EXISTS t (id INTEGER PRIMARY KEY, v TEXT)")
    check("rw exec creates table", ins ~= nil and ierr == nil)
    ins, ierr = sqlite3.exec(rw, "INSERT INTO t (v) VALUES ('hello')")
    check("rw exec writes", ins ~= nil and ierr == nil)

    -- reads go through the read-only handle
    local rows, rerr = sqlite3.query_ro(ro, "SELECT v FROM t WHERE v = ?", "hello")
    check("ro query_ro reads", rows ~= nil and rows[1] and rows[1].v == "hello" and rerr == nil)

    -- a mis-routed write down the read-only handle fails loudly with
    -- SQLITE_READONLY (primary code 8) at step
    local w, werr = sqlite3.query_ro(ro, "INSERT INTO t (v) VALUES ('nope')")
    check("ro write fails loudly", w == nil and werr ~= nil)
    check("ro write is SQLITE_READONLY", werr ~= nil and werr.code == 8)

    -- the read-write-only entry points reject the read-only handle with a
    -- route error before SQLite is reached
    w, werr = sqlite3.exec(ro, "INSERT INTO t (v) VALUES ('nope')")
    check("exec on ro is a route error", w == nil and werr ~= nil and werr.op == "route")

    sqlite3.close(ro)
    sqlite3.close(rw)

    print(string.format("PASS: %d sqlite3 assertions", total))
    lunet.stop()
end)
