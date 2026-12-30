local Lang = {}

local STEPS = 200000
local DEPTH = 120
local MAX_TEXT = 100000

local BREAK, CONTINUE, RETURN = 1, 2, 3

local KEYWORDS = {}
for word in ("and break do else elseif end false for function if in local nil not or repeat return then true until while"):gmatch("%a+") do KEYWORDS[word] = true end

local SYMBOLS = {
    "...", "..=", "//=", "==", "~=", "<=", ">=", "..", "//", "+=", "-=", "*=", "/=", "%=", "^=", "::",
    "+", "-", "*", "/", "%", "^", "#", "<", ">", "=", "(", ")", "{", "}", "[", "]", ";", ":", ",", ".",
}

local ESCAPES = { n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v", ["\\"] = "\\", ['"'] = '"', ["'"] = "'", ["`"] = "`", ["{"] = "{", ["\n"] = "\n" }

local OWN_PREFIX = nil
do
    local _, message = pcall(function() error("x") end)
    OWN_PREFIX = tostring(message):match("^(.-):%d+: x$")
end

local function plain(message)
    message = tostring(message)
    if OWN_PREFIX and message:sub(1, #OWN_PREFIX) == OWN_PREFIX then message = message:sub(#OWN_PREFIX + 1):gsub("^:%d+: ", "") end
    return message
end

local function syntax(line, text)
    error({ syntax = true, text = "line " .. line .. ": " .. text }, 0)
end

local function read_escape(src, i, line, out)
    local c = src:sub(i, i)
    if ESCAPES[c] then
        out[#out + 1] = ESCAPES[c]
        return i + 1
    elseif c == "x" then
        local hex = src:match("^%x%x", i + 1)
        if not hex then syntax(line, "bad \\x escape") end
        out[#out + 1] = string.char(tonumber(hex, 16) :: number)
        return i + 3
    elseif c == "z" then
        return select(2, src:find("^%s*", i + 1)) + 1
    elseif c == "u" then
        local hex, stop = src:match("^{(%x+)}()", i + 1)
        if not hex then syntax(line, "bad \\u escape") end
        out[#out + 1] = utf8.char(tonumber(hex, 16) :: number)
        return stop
    end
    local digits = src:match("^%d%d?%d?", i)
    if not digits or tonumber(digits) > 255 then syntax(line, "bad escape in a text") end
    out[#out + 1] = string.char(tonumber(digits) :: number)
    return i + #digits
end

local tokenize

local function read_template(src, i, line)
    local parts, buf = {}, {}
    while true do
        local c = src:sub(i, i)
        if c == "" or c == "\n" then
            syntax(line, "a `text` is not closed")
        elseif c == "`" then
            parts[#parts + 1] = table.concat(buf)
            return parts, i + 1
        elseif c == "\\" then
            i = read_escape(src, i + 1, line, buf)
        elseif c == "{" then
            parts[#parts + 1] = table.concat(buf)
            buf = {}
            local tokens, stop = tokenize(src, i + 1, line, true)
            parts[#parts + 1] = tokens
            i = stop
        else
            buf[#buf + 1] = c
            i += 1
        end
    end
end

function tokenize(src, i, line, nested)
    local tokens, braces = {}, 0
    local function add(kind, value) tokens[#tokens + 1] = { kind = kind, value = value, line = line } end
    while true do
        local from, to = src:find("^[ \t\r]+", i)
        if from then i = to + 1 end
        local c = src:sub(i, i)
        if c == "" then
            if nested then syntax(line, "a { in a `text` is not closed") end
            add("end of file", "end of file")
            return tokens, i
        elseif c == "\n" then
            line += 1
            i += 1
        elseif src:sub(i, i + 1) == "--" then
            local eq = src:match("^%-%-%[(=*)%[", i)
            if eq then
                local _, stop = src:find("]" .. eq .. "]", i, true)
                if not stop then syntax(line, "a comment is not closed") end
                line += select(2, src:sub(i, stop):gsub("\n", ""))
                i = stop + 1
            else
                i = src:find("\n", i, true) or #src + 1
            end
        elseif c:find("[%a_]") then
            local word = src:match("^[%w_]+", i)
            add(KEYWORDS[word] and word or "name", word)
            i += #word
        elseif c:find("%d") or src:find("^%.%d", i) then
            local raw = src:match("^0[xX][%x_]+", i) or src:match("^0[bB][01_]+", i)
            if not raw then
                raw = src:match("^[%d_]*%.?[%d_]*", i)
                if src:sub(i, i + #raw):find("%.%.$") then raw = raw:gsub("%.$", "") end
                raw ..= src:match("^[eE][+-]?%d+", i + #raw) or ""
            end
            local digits = raw:gsub("_", "")
            local value = digits:find("^0[bB]") and tonumber(digits:sub(3), 2) or tonumber(digits)
            if not value or src:find("^[%a_]", i + #raw) then syntax(line, "bad number") end
            add("number", value)
            i += #raw
        elseif c == '"' or c == "'" then
            local buf = {}
            i += 1
            while true do
                local d = src:sub(i, i)
                if d == "" or d == "\n" then syntax(line, "a text is not closed") end
                if d == c then break end
                if d == "\\" then
                    i = read_escape(src, i + 1, line, buf)
                else
                    buf[#buf + 1] = d
                    i += 1
                end
            end
            i += 1
            add("string", table.concat(buf))
        elseif c == "`" then
            local parts, stop = read_template(src, i + 1, line)
            add("template", parts)
            i = stop
        elseif src:find("^%[=*%[", i) then
            local eq = src:match("^%[(=*)%[", i)
            local first = i + #eq + 2
            local last, stop = src:find("]" .. eq .. "]", first, true)
            if not last then syntax(line, "a [[text]] is not closed") end
            local text = src:sub(first, last - 1)
            add("string", (text:gsub("\r\n", "\n"):gsub("^\n", "")))
            line += select(2, text:gsub("\n", ""))
            i = stop + 1
        else
            local found = nil
            for _, symbol in ipairs(SYMBOLS) do
                if src:sub(i, i + #symbol - 1) == symbol then
                    found = symbol
                    break
                end
            end
            if not found then syntax(line, "unexpected character " .. c) end
            if nested then
                if found == "{" then
                    braces += 1
                elseif found == "}" then
                    if braces == 0 then
                        add("end of file", "}")
                        return tokens, i + 1
                    end
                    braces -= 1
                end
            end
            add(found, found)
            i += #found
        end
    end
end

local BINARY = {
    ["or"] = { 1, 1 }, ["and"] = { 2, 2 },
    ["<"] = { 3, 3 }, [">"] = { 3, 3 }, ["<="] = { 3, 3 }, [">="] = { 3, 3 }, ["~="] = { 3, 3 }, ["=="] = { 3, 3 },
    [".."] = { 5, 4 }, ["+"] = { 6, 6 }, ["-"] = { 6, 6 },
    ["*"] = { 7, 7 }, ["/"] = { 7, 7 }, ["//"] = { 7, 7 }, ["%"] = { 7, 7 }, ["^"] = { 10, 9 },
}
local UNARY_LEVEL = 8

local OPS = {
    ["+"] = function(a, b) return a + b end, ["-"] = function(a, b) return a - b end,
    ["*"] = function(a, b) return a * b end, ["/"] = function(a, b) return a / b end,
    ["//"] = function(a, b) return a // b end, ["%"] = function(a, b) return a % b end,
    ["^"] = function(a, b) return a ^ b end,
    ["=="] = function(a, b) return a == b end, ["~="] = function(a, b) return a ~= b end,
    ["<"] = function(a, b) return a < b end, [">"] = function(a, b) return a > b end,
    ["<="] = function(a, b) return a <= b end, [">="] = function(a, b) return a >= b end,
    [".."] = function(a, b)
        local text = a .. b
        if type(text) == "string" and #text > MAX_TEXT then error("a text got too long", 0) end
        return text
    end,
}
local ASSIGN = { ["+="] = "+", ["-="] = "-", ["*="] = "*", ["/="] = "/", ["//="] = "//", ["%="] = "%", ["^="] = "^", ["..="] = ".." }

local function compile(src, state, env)
    local tokens = tokenize(src, 1, 1, false)
    local at = 1
    local token = tokens[1]
    local scope = nil

    local function step()
        state.steps -= 1
        if state.steps < 0 then error("it runs too long (an endless loop?)", 0) end
    end

    local function advance()
        local old = token
        at += 1
        token = tokens[at] or token
        return old
    end
    local function check(kind) return token.kind == kind end
    local function accept(kind)
        if token.kind == kind then return advance() end
        return nil
    end
    local function describe(t) return t.kind == "name" and t.value or t.kind == "string" and "a text" or t.kind == "number" and tostring(t.value) or t.kind end
    local function expect(kind, opened, line)
        if token.kind ~= kind then
            local where = opened and line ~= token.line and " to close " .. opened .. " in line " .. line or ""
            syntax(token.line, kind .. " expected" .. where .. ", found " .. describe(token))
        end
        return advance()
    end

    local function open(is_function) scope = { parent = scope, names = {}, n = 1, is_function = is_function } end
    local function close() scope = scope.parent end
    local function declare(name)
        scope.n += 1
        scope.names[name] = scope.n
        return scope.n
    end
    local function resolve(name)
        local up, s = 0, scope
        while s do
            local index = s.names[name]
            if index then return up, index end
            up += 1
            s = s.parent
        end
        return nil
    end

    local expression, block, body_of

    local function pack_list(list)
        local n = #list
        if n == 0 then return function() return { n = 0 } end end
        local last = list[n]
        if last.multi then
            return function(s)
                local out = { n = n - 1 }
                for i = 1, n - 1 do out[i] = list[i].get(s) end
                local rest = table.pack(last.multi(s))
                for i = 1, rest.n do out[n - 1 + i] = rest[i] end
                out.n = n - 1 + rest.n
                return out
            end
        end
        return function(s)
            local out = { n = n }
            for i = 1, n do out[i] = list[i].get(s) end
            return out
        end
    end

    local function expression_list()
        local list = { expression(0) }
        while accept(",") do list[#list + 1] = expression(0) end
        return list
    end

    local function call_node(target, list, line, method)
        local n = #list
        local a, b, c = list[1], list[2], list[3]
        local many = n > 3 or n > 0 and list[n].multi ~= nil
        local pack = many and pack_list(list) or nil
        local what = target.name or method
        local function find(s)
            local f, self = nil, nil
            if method then
                self = target.get(s)
                state.line = line
                if type(self) == "string" then f = env.string[method] else f = self[method] end
            else
                f = target.get(s)
            end
            state.line = line
            if type(f) ~= "function" then error((method or what or "this") .. " is not a function (it is " .. type(f) .. ")", 0) end
            step()
            return f, self
        end
        local multi
        if method then
            multi = function(s)
                local f, self = find(s)
                if many then
                    local args = pack(s)
                    state.line = line
                    return f(self, unpack(args, 1, args.n))
                end
                if n == 0 then return f(self) end
                if n == 1 then return f(self, a.get(s)) end
                if n == 2 then return f(self, a.get(s), b.get(s)) end
                return f(self, a.get(s), b.get(s), c.get(s))
            end
        else
            multi = function(s)
                local f = find(s)
                if many then
                    local args = pack(s)
                    state.line = line
                    return f(unpack(args, 1, args.n))
                end
                if n == 0 then return f() end
                if n == 1 then return f(a.get(s)) end
                if n == 2 then return f(a.get(s), b.get(s)) end
                return f(a.get(s), b.get(s), c.get(s))
            end
        end
        return { multi = multi, call = true, get = function(s) return (multi(s)) end }
    end

    local function index_node(object, key, line, name)
        return {
            name = name,
            get = function(s)
                local o, k = object.get(s), key.get(s)
                state.line = line
                if type(o) == "string" then return env.string[k] end
                if o == nil then error((object.name or "a value") .. " is nil, it has no " .. tostring(k), 0) end
                return o[k]
            end,
            set = function(s)
                local o, k = object.get(s), key.get(s)
                return function(value)
                    state.line = line
                    if o == nil then error((object.name or "a value") .. " is nil, " .. tostring(k) .. " cannot be set", 0) end
                    o[k] = value
                end
            end,
        }
    end

    local function constant(value) return { get = function() return value end } end

    local function name_node(name, line)
        local up, index = resolve(name)
        if not up then
            return {
                name = name,
                get = function() return env[name] end,
                set = function() return function(value) env[name] = value end end,
            }
        end
        local get
        if up == 0 then
            get = function(s) return s[index] end
        elseif up == 1 then
            get = function(s) return s[1][index] end
        elseif up == 2 then
            get = function(s) return s[1][1][index] end
        else
            get = function(s)
                for _ = 1, up do s = s[1] end
                return s[index]
            end
        end
        return {
            name = name, get = get,
            set = function(s)
                for _ = 1, up do s = s[1] end
                return function(value) s[index] = value end
            end,
        }
    end

    local function table_node()
        local line = expect("{").line
        local fields, list = {}, {}
        while not check("}") do
            if check("[") then
                advance()
                local key = expression(0)
                expect("]")
                expect("=")
                fields[#fields + 1] = { key, expression(0) }
            elseif check("name") and tokens[at + 1].kind == "=" then
                local key = constant(advance().value)
                advance()
                fields[#fields + 1] = { key, expression(0) }
            else
                list[#list + 1] = expression(0)
            end
            if not (accept(",") or accept(";")) then break end
        end
        expect("}", "{", line)
        local pack = pack_list(list)
        return { get = function(s)
            local out = {}
            if #list > 0 then
                out = pack(s)
                out.n = nil
            end
            for _, field in ipairs(fields) do
                local key = field[1].get(s)
                state.line = line
                out[key] = field[2].get(s)
            end
            return out
        end }
    end

    function body_of(line, self)
        open(true)
        if self then declare("self") end
        expect("(")
        while not check(")") do
            if accept("...") then
                scope.vararg = true
                break
            end
            declare(expect("name").value)
            if check(":") then syntax(token.line, "types after a name are not supported here") end
            if not accept(",") then break end
        end
        expect(")")
        local params, vararg = scope.n - 1, scope.vararg
        local run = block(true)
        expect("end", "function", line)
        close()
        return { get = function(outer)
            return function(...)
                step()
                if state.depth >= DEPTH then error("too many calls inside each other", 0) end
                state.depth += 1
                local s = { outer, ... }
                if vararg then s.rest = table.pack(select(params + 1, ...)) end
                local signal, values = run(s)
                state.depth -= 1
                if signal == RETURN then
                    if values.n == 1 then return values[1] end
                    return unpack(values, 1, values.n)
                end
                return
            end
        end }
    end

    local function primary()
        local t = token
        local node
        if t.kind == "name" then
            advance()
            node = name_node(t.value, t.line)
        elseif t.kind == "(" then
            advance()
            local inner = expression(0)
            expect(")", "(", t.line)
            node = { get = inner.get, name = inner.name }
        else
            syntax(t.line, "unexpected " .. describe(t))
        end
        while true do
            t = token
            if t.kind == "." then
                advance()
                local key = token.kind == "name" and advance() or KEYWORDS[token.kind] and advance() or expect("name")
                node = index_node(node, constant(key.value), t.line, key.value)
            elseif t.kind == "[" then
                advance()
                local key = expression(0)
                expect("]", "[", t.line)
                node = index_node(node, key, t.line, nil)
            else
                local method = nil
                if t.kind == ":" then
                    advance()
                    method = expect("name").value
                end
                if check("(") then
                    if not method and token.line ~= tokens[at - 1].line then return node end
                    local line = advance().line
                    local list = check(")") and {} or expression_list()
                    expect(")", "(", line)
                    node = call_node(node, list, line, method)
                elseif check("string") then
                    node = call_node(node, { constant(advance().value) }, t.line, method)
                elseif check("{") then
                    node = call_node(node, { table_node() }, t.line, method)
                elseif method then
                    syntax(token.line, "( expected after :" .. method)
                else
                    return node
                end
            end
        end
    end

    local function template_node(parts)
        local nodes = {}
        for i, part in ipairs(parts) do
            if type(part) == "string" then
                nodes[i] = constant(part)
            else
                local old_tokens, old_at, old_token = tokens, at, token
                tokens, at, token = part, 1, part[1]
                nodes[i] = expression(0)
                if token.kind ~= "end of file" then syntax(token.line, "} expected in a `text`") end
                tokens, at, token = old_tokens, old_at, old_token
            end
        end
        return { get = function(s)
            local out = {}
            for i, node in ipairs(nodes) do out[i] = tostring(node.get(s)) end
            return table.concat(out)
        end }
    end

    local function simple()
        local t = token
        if t.kind == "number" or t.kind == "string" then
            advance()
            return constant(t.value)
        elseif t.kind == "template" then
            advance()
            return template_node(t.value)
        elseif t.kind == "nil" then
            advance()
            return constant(nil)
        elseif t.kind == "true" or t.kind == "false" then
            advance()
            return constant(t.kind == "true")
        elseif t.kind == "{" then
            return table_node()
        elseif t.kind == "function" then
            advance()
            return body_of(t.line, false)
        elseif t.kind == "..." then
            advance()
            local up, s = 0, scope
            while s and not s.is_function do
                up += 1
                s = s.parent
            end
            if s and not s.vararg then syntax(t.line, "... is only known in a function that takes ...") end
            local function rest(r)
                for _ = 1, up do r = r[1] end
                return r.rest or { n = 0 }
            end
            return { get = function(r) return rest(r)[1] end, multi = function(r)
                local values = rest(r)
                return unpack(values, 1, values.n)
            end }
        elseif t.kind == "if" then
            advance()
            local cases = {}
            repeat
                local condition = expression(0)
                expect("then")
                cases[#cases + 1] = { condition.get, expression(0).get }
            until not accept("elseif")
            expect("else")
            local otherwise = expression(0).get
            return { get = function(s)
                for _, case in ipairs(cases) do
                    if case[1](s) then return case[2](s) end
                end
                return otherwise(s)
            end }
        end
        return primary()
    end

    function expression(limit)
        local left
        local t = token
        if t.kind == "not" then
            advance()
            local value = expression(UNARY_LEVEL).get
            left = { get = function(s) return not value(s) end }
        elseif t.kind == "-" then
            advance()
            local value = expression(UNARY_LEVEL)
            left = { get = function(s)
                local v = value.get(s)
                state.line = t.line
                if v == nil then error((value.name or "a value") .. " is nil, it cannot be used in a calculation", 0) end
                return -v
            end }
        elseif t.kind == "#" then
            advance()
            local value = expression(UNARY_LEVEL)
            left = { get = function(s)
                local v = value.get(s)
                state.line = t.line
                if v == nil then error((value.name or "a value") .. " is nil, it has no length", 0) end
                return #v
            end }
        else
            left = simple()
        end
        while true do
            local op = token.kind
            local level = BINARY[op]
            if not level or level[1] <= limit then return left end
            local line = advance().line
            local l, right = left, expression(level[2])
            local a, b = l.get, right.get
            if op == "and" then
                left = { get = function(s) return a(s) and b(s) end }
            elseif op == "or" then
                left = { get = function(s) return a(s) or b(s) end }
            elseif op == "==" then
                left = { get = function(s) return a(s) == b(s) end }
            elseif op == "~=" then
                left = { get = function(s) return a(s) ~= b(s) end }
            else
                local f = OPS[op]
                left = { get = function(s)
                    local x, y = a(s), b(s)
                    state.line = line
                    if x == nil or y == nil then error(((x == nil and l or right).name or "a value") .. " is nil, it cannot be used with " .. op, 0) end
                    return f(x, y)
                end }
            end
        end
    end

    local function block_ends()
        local k = token.kind
        return k == "end" or k == "else" or k == "elseif" or k == "until" or k == "end of file"
    end

    local function inner_block()
        open(false)
        local run = block(true)
        close()
        return function(s) return run({ s }) end
    end

    local function if_statement()
        local line = advance().line
        local cases, otherwise = {}, nil
        repeat
            local condition = expression(0)
            expect("then")
            cases[#cases + 1] = { condition.get, inner_block() }
        until not accept("elseif")
        if accept("else") then otherwise = inner_block() end
        expect("end", "if", line)
        return function(s)
            for _, case in ipairs(cases) do
                if case[1](s) then return case[2](s) end
            end
            if otherwise then return otherwise(s) end
            return nil
        end
    end

    local function for_statement()
        local line = advance().line
        local names = { expect("name").value }
        if check(":") then syntax(token.line, "types after a name are not supported here") end
        if check("=") then
            advance()
            local from = expression(0)
            expect(",")
            local to = expression(0)
            local by = accept(",") and expression(0) or constant(1)
            expect("do")
            open(false)
            declare(names[1])
            local run = block(true)
            close()
            expect("end", "for", line)
            return function(s)
                local a, b, c = from.get(s), to.get(s), by.get(s)
                state.line = line
                if type(a) ~= "number" or type(b) ~= "number" or type(c) ~= "number" then error("for needs numbers", 0) end
                if c == 0 then error("the step of for is 0", 0) end
                for i = a, b, c do
                    step()
                    local signal, values = run({ s, i })
                    if signal == BREAK then break end
                    if signal == RETURN then return signal, values end
                end
                return nil
            end
        end
        while accept(",") do names[#names + 1] = expect("name").value end
        expect("in")
        local list = pack_list(expression_list())
        expect("do")
        open(false)
        for _, name in ipairs(names) do declare(name) end
        local run = block(true)
        close()
        expect("end", "for", line)
        return function(s)
            local values = list(s)
            local f, object, control = values[1], values[2], values[3]
            state.line = line
            if type(f) == "table" then
                f, object, control = next, f, nil
            elseif type(f) ~= "function" then
                error("for cannot go through " .. type(f), 0)
            end
            while true do
                step()
                local inner = { s, f(object, control) }
                control = inner[2]
                if control == nil then break end
                local signal, result = run(inner)
                if signal == BREAK then break end
                if signal == RETURN then return signal, result end
            end
            return nil
        end
    end

    local function local_statement()
        advance()
        if check("function") then
            local line = advance().line
            local index = declare(expect("name").value)
            local f = body_of(line, false)
            return function(s) s[index] = f.get(s) end
        end
        local names = {}
        repeat
            names[#names + 1] = expect("name").value
            if check(":") then syntax(token.line, "types after a name are not supported here") end
        until not accept(",")
        local list = accept("=") and expression_list() or {}
        local first = nil
        for _, name in ipairs(names) do
            local index = declare(name)
            first = first or index
        end
        if #names == 1 and #list == 1 then
            local get = list[1].get
            return function(s) s[first] = get(s) end
        end
        local pack, n = pack_list(list), #names
        return function(s)
            local values = pack(s)
            for i = 1, n do s[first + i - 1] = values[i] end
        end
    end

    local function function_statement()
        local line = advance().line
        local t = expect("name")
        local target = name_node(t.value, t.line)
        local method = false
        while check(".") or check(":") do
            method = advance().kind == ":"
            local key = expect("name")
            target = index_node(target, constant(key.value), key.line, key.value)
            if method then break end
        end
        local f = body_of(line, method)
        return function(s) target.set(s)(f.get(s)) end
    end

    local function return_statement()
        advance()
        local list = {}
        if not block_ends() and not check(";") then list = expression_list() end
        accept(";")
        if not block_ends() then syntax(token.line, "nothing may follow return in a block, found " .. describe(token)) end
        local pack = pack_list(list)
        return function(s) return RETURN, pack(s) end
    end

    local function expression_statement()
        local line = token.line
        local node = primary()
        if check("=") or check(",") then
            local targets = { node }
            while accept(",") do targets[#targets + 1] = primary() end
            expect("=")
            for _, target in ipairs(targets) do
                if not target.set then syntax(line, "this cannot be given a value") end
            end
            local list = expression_list()
            if #targets == 1 and #list == 1 then
                local set, get = node.set, list[1].get
                return function(s)
                    local put = set(s)
                    put(get(s))
                end
            end
            local pack = pack_list(list)
            return function(s)
                local puts = {}
                for i, target in ipairs(targets) do puts[i] = target.set(s) end
                local values = pack(s)
                for i, put in ipairs(puts) do put(values[i]) end
            end
        end
        local op = ASSIGN[token.kind]
        if op then
            if not node.set then syntax(line, "this cannot be given a value") end
            advance()
            local value, f = expression(0), OPS[op]
            return function(s)
                local x, y = node.get(s), value.get(s)
                state.line = line
                if x == nil or y == nil then error(((x == nil and node or value).name or "a value") .. " is nil, it cannot be used with " .. op, 0) end
                node.set(s)(f(x, y))
            end
        end
        if not node.call then syntax(line, "a command expected, found " .. (node.name or "a value")) end
        local run = node.multi
        return function(s) run(s) end
    end

    local loops = 0

    local function statement()
        local t = token
        local k = t.kind
        if k == "if" then return if_statement() end
        if k == "local" then return local_statement() end
        if k == "function" then return function_statement() end
        if k == "return" then return return_statement() end
        if k == "do" then
            advance()
            local run = inner_block()
            expect("end", "do", t.line)
            return run
        end
        if k == "for" then
            loops += 1
            local run = for_statement()
            loops -= 1
            return run
        end
        if k == "while" then
            advance()
            local condition = expression(0).get
            expect("do")
            loops += 1
            local run = inner_block()
            loops -= 1
            expect("end", "while", t.line)
            return function(s)
                while condition(s) do
                    step()
                    local signal, values = run(s)
                    if signal == BREAK then break end
                    if signal == RETURN then return signal, values end
                end
                return nil
            end
        end
        if k == "repeat" then
            advance()
            open(false)
            loops += 1
            local run = block(true)
            loops -= 1
            expect("until", "repeat", t.line)
            local condition = expression(0).get
            close()
            return function(s)
                while true do
                    step()
                    local inner = { s }
                    local signal, values = run(inner)
                    if signal == BREAK then break end
                    if signal == RETURN then return signal, values end
                    if condition(inner) then break end
                end
                return nil
            end
        end
        if k == "break" then
            if loops == 0 then syntax(t.line, "break outside a loop") end
            advance()
            return function() return BREAK end
        end
        if k == "name" and t.value == "continue" then
            local following = tokens[at + 1]
            local f = following.kind
            if KEYWORDS[f] or f == "name" or f == "end of file" or f == ";" then
                if loops == 0 then syntax(t.line, "continue outside a loop") end
                advance()
                return function() return CONTINUE end
            end
        end
        return expression_statement()
    end

    function block()
        local list, lines = {}, {}
        local outer_loops = loops
        if scope.is_function then loops = 0 end
        while not block_ends() do
            if not accept(";") then
                lines[#lines + 1] = token.line
                local last = token.kind == "return"
                list[#list + 1] = statement()
                accept(";")
                if last then break end
            end
        end
        loops = outer_loops
        local n = #list
        return function(s)
            for i = 1, n do
                state.line = lines[i]
                local signal, values = list[i](s)
                if signal then return signal, values end
            end
            return nil
        end
    end

    open(true)
    scope.vararg = true
    local run = block(true)
    if token.kind ~= "end of file" then syntax(token.line, "unexpected " .. describe(token)) end
    return run
end

local function make_env(state, log)
    local env = {}
    local function copy(from, without)
        local out = {}
        for name, value in pairs(from) do
            if not (without and without[name]) then out[name] = value end
        end
        return out
    end
    env.math = copy(math, { randomseed = true })
    env.table = copy(table, { create = true, freeze = true })
    env.string = copy(string)
    env.string.rep = function(text, n)
        text, n = tostring(text), tonumber(n) or 0
        if #text * n > MAX_TEXT then error("string.rep: the text gets too long", 0) end
        return string.rep(text, n)
    end
    env.bit32 = copy(bit32)
    for name, value in pairs({
        pairs = pairs, ipairs = ipairs, next = next, select = select, type = type, tostring = tostring,
        tonumber = tonumber, unpack = unpack,
    }) do env[name] = value end
    env.error = function(message) error(type(message) == "table" and message or tostring(message), 0) end
    env.assert = function(value, message, ...)
        if not value then error(message == nil and "assertion failed" or tostring(message), 0) end
        return value, message, ...
    end
    env.pcall = function(f, ...)
        local depth = state.depth
        local out = table.pack(pcall(f, ...))
        state.depth = depth
        if state.steps < 0 then error("it runs too long (an endless loop?)", 0) end
        if not out[1] then out[2] = plain(out[2]) end
        return unpack(out, 1, out.n)
    end
    env.print = function(...)
        local parts = {}
        for i, value in ipairs({ ... }) do parts[i] = tostring(value) end
        log(table.concat(parts, " "):sub(1, 400))
    end
    return env
end

function Lang.call(program, f, ...)
    local state = program.state
    state.steps, state.depth, state.line = STEPS, 0, nil
    local out = table.pack(pcall(f, ...))
    if out[1] then return unpack(out, 1, out.n) end
    local message = out[2]
    if type(message) == "table" then message = message.text or "error" end
    return false, (state.line and "line " .. state.line .. ": " or "") .. plain(message)
end

function Lang.run(src, log)
    if type(src) ~= "string" then return nil, "no text" end
    src = src:gsub("^\239\187\191", "")
    local state = { steps = STEPS, depth = 0, line = nil }
    local program = { state = state }
    local ok, run = pcall(compile, src, state, make_env(state, log or function() end))
    if not ok then return nil, type(run) == "table" and run.text or plain(run) end
    local done, value = Lang.call(program, function()
        local signal, values = run({ false })
        if signal == RETURN then return values[1] end
        return nil
    end)
    if not done then return nil, value end
    return program, value
end

return Lang
