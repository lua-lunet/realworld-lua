package.path = "./?.lua;" .. package.path

local http = require("lunet.http")

local total = 0

local function check(name, condition)
    total = total + 1
    if not condition then error("FAIL: " .. name, 2) end
end

local function read_chunks(chunks)
    local index = 0
    return function()
        index = index + 1
        return chunks[index]
    end
end

local response = http.response(200, {
    ["Content-Type"] = "text/plain",
    ["content-type"] = "application/problem+json",
    ["Connection"] = "keep-alive",
    ["Content-Length"] = "999",
}, "ok", nil, false)
check("one normalized content type", select(2, response:gsub("[Cc]ontent%-[Tt]ype:", "")) == 1)
check("one generated content length", select(2, response:gsub("[Cc]ontent%-[Ll]ength:", "")) == 1)
check("connection is explicitly close", response:find("connection: close\r\n", 1, true) ~= nil)
check("caller content length is ignored", response:find("999", 1, true) == nil)

local request = assert(http.read_request(read_chunks({
    "POST /api/users HTTP/1.1\r\nHost: example.test\r\nContent-L",
    "ength: 5\r\n\r\nhe",
    "llo",
})))
check("fragmented request method", request.method == "POST")
check("fragmented request body", request.body == "hello")

-- Persistent semantics: responses are persistent by default and the opt-out
-- declares close; the connection wrapper serves buffered requests sequentially;
-- the query string is split before routing.
local default_response = http.response(200, nil, "ok")
check("response persistent by default", default_response:find("\r\nconnection:", 1, true) == nil)
local close_response = http.response(200, nil, "ok", nil, false)
check("persistent=false declares close", close_response:find("connection: close\r\n", 1, true) ~= nil)

local conn = http.new_connection(read_chunks({
    "GET /health?x=1 HTTP/1.1\r\nHost: example.test\r\n\r\n",
    "GET /api/articles HTTP/1.1\r\nHost: example.test\r\n\r\n",
}))
local first, ferr, fstatus = conn:next_request()
check("keep-alive serves first request", first ~= nil and first.method == "GET" and first.path == "/health")
check("query string split before routing", first ~= nil and first.query_string == "x=1" and first.persistent_connection)
local second, serr, sstatus = conn:next_request()
check("keep-alive serves second request", second ~= nil and second.path == "/api/articles" and serr == nil and sstatus == nil)

local function rejected(name, raw, expected_error, expected_status)
    local parsed, err, status = http.parse_request(raw)
    check(name .. " rejected", parsed == nil)
    check(name .. " error", err == expected_error)
    check(name .. " status", status == expected_status)
end

rejected("incomplete body", "POST /api/users HTTP/1.1\r\nHost: example.test\r\nContent-Length: 5\r\n\r\nno", "Incomplete request body", 400)
rejected("invalid content length", "POST /api/users HTTP/1.1\r\nHost: example.test\r\nContent-Length: 2x\r\n\r\n", "Invalid Content-Length", 400)
rejected("duplicate content length", "POST /api/users HTTP/1.1\r\nHost: example.test\r\nContent-Length: 1\r\ncontent-length: 1\r\n\r\na", "Duplicate HTTP header", 400)
rejected("transfer encoding", "POST /api/users HTTP/1.1\r\nHost: example.test\r\nTransfer-Encoding: gzip\r\n\r\n", "Transfer-Encoding is not supported", 501)
rejected("pipelined bytes", "GET /health HTTP/1.1\r\nHost: example.test\r\n\r\nGET /health HTTP/1.1\r\nHost: example.test\r\n\r\n", "Unexpected data after request body", 400)
rejected("unsupported version", "GET /health HTTP/2.0\r\nHost: example.test\r\n\r\n", "HTTP version not supported", 505)
rejected("oversized headers", "GET /health HTTP/1.1\r\nHost: example.test\r\nX-Test: " .. string.rep("a", http.MAX_HEADER_BYTES) .. "\r\n\r\n", "Request headers too large", 431)
rejected("oversized body", "POST /health HTTP/1.1\r\nHost: example.test\r\nContent-Length: " .. (http.MAX_BODY_BYTES + 1) .. "\r\n\r\n", "Request body too large", 413)

local parsed, err, status = http.read_request(read_chunks({
    "POST /health HTTP/1.1\r\nHost: example.test\r\nContent-Length: 3\r\n\r\nab",
}))
check("incremental EOF rejected", parsed == nil and err == "Incomplete HTTP request" and status == 400)

print(string.format("PASS: %d HTTP transport assertions", total))
