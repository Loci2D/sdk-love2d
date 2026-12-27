-- ============================================================================
-- Loci2D - Protobuf & Schema Loader Module
-- Local descriptor selection and private lua-protobuf state.
-- ============================================================================

local schema_module = {}

local pb = nil
local active
local modname = ... or "loci.network.schema"
local prefix = modname:match("^(.-)network%.schema$") or "loci."
local contract = require(prefix .. "network.contract")

-- Discover directories of current script and SDK root to locate adjacent 'lib/' folder
local script_dir = ""
local sdk_root = ""
local info = debug.getinfo(1, "S")
if info and info.source and info.source:sub(1, 1) == "@" then
    local src_path = info.source:sub(2)
    script_dir = src_path:match("^(.*[/\\])") or ""
    sdk_root = src_path:match("^(.*)loci[/\\]network[/\\]") or ""
end

local cpath_candidates = {
    sdk_root .. "lib/?.so",
    sdk_root .. "lib/?.dylib",
    sdk_root .. "lib/?.dll",
    sdk_root .. "?.so",
    sdk_root .. "?.dylib",
    sdk_root .. "?.dll",
    script_dir .. "lib/?.so",
    script_dir .. "lib/?.dylib",
    script_dir .. "lib/?.dll",
    script_dir .. "../../lib/?.so",
    script_dir .. "../../lib/?.dylib",
    script_dir .. "../../lib/?.dll",
    "./?.so", "./lib/?.so", "./loci2d/lib/?.so", "./client/loci2d/lib/?.so",
    "./?.dylib", "./lib/?.dylib", "./loci2d/lib/?.dylib", "./client/loci2d/lib/?.dylib",
    "./?.dll", "./lib/?.dll", "./loci2d/lib/?.dll", "./client/loci2d/lib/?.dll",
    "sdks/love2d/lib/?.so", "../../sdks/love2d/lib/?.so"
}
for _, pat in ipairs(cpath_candidates) do
    if not package.cpath:find(pat, 1, true) then
        package.cpath = package.cpath .. ";" .. pat
    end
end

local path_candidates = {
    sdk_root .. "lib/?.lua",
    sdk_root .. "?.lua",
    script_dir .. "lib/?.lua",
    script_dir .. "../../lib/?.lua",
    "./?.lua", "./lib/?.lua", "./loci2d/lib/?.lua", "./client/loci2d/lib/?.lua",
    "./loci2d/?.lua", "./client/loci2d/?.lua",
    "sdks/love2d/lib/?.lua", "../../sdks/love2d/lib/?.lua"
}
for _, pat in ipairs(path_candidates) do
    if not package.path:find(pat, 1, true) then
        package.path = package.path .. ";" .. pat
    end
end

-- On Android, native libraries in APK jniLibs/<abi>/ must be named lib*.so (e.g. libpb.so).
-- Ensure matching lib?.so patterns exist alongside ?.so entries in package.cpath.
if love and love.system and love.system.getOS and love.system.getOS() == "Android" then
    local extra_cpaths = {}
    for entry in package.cpath:gmatch("[^;]+") do
        if entry:sub(-4) == "?.so" and entry:sub(-7) ~= "lib?.so" then
            local lib_entry = entry:sub(1, -5) .. "lib?.so"
            if not package.cpath:find(lib_entry, 1, true) then
                table.insert(extra_cpaths, lib_entry)
            end
        end
    end
    if #extra_cpaths > 0 then
        package.cpath = package.cpath .. ";" .. table.concat(extra_cpaths, ";")
    end
    if not package.cpath:find(";lib?.so", 1, true) then
        package.cpath = package.cpath .. ";lib?.so"
    end
end

-- Load the native module. Text parsing is deferred until descriptor selection.
local ok_pb, res_pb = pcall(require, "pb")
if not ok_pb and love and love.system and love.system.getOS and love.system.getOS() == "Android" and package and package.loadlib then
    local loader, load_err = package.loadlib("libpb.so", "luaopen_pb")
    if type(loader) == "function" then
        local ok_init, mod = pcall(loader)
        if ok_init and mod then
            ok_pb = true
            res_pb = mod
            package.loaded["pb"] = mod
        else
            print("[Warning] luaopen_pb failed on Android: " .. tostring(mod))
        end
    else
        print("[Warning] package.loadlib('libpb.so', 'luaopen_pb') failed: " .. tostring(load_err))
    end
end
if ok_pb then
    pb = res_pb
else
    print("[Warning] 'lua-protobuf' module not found.")
end

local function read_file(path)
    local f = io.open(path, "rb")
    if f then
        local content = f:read("*a")
        f:close()
        return content or ""
    end
    if love and love.filesystem and love.filesystem.getInfo and love.filesystem.getInfo(path) then
        return love.filesystem.read(path) or ""
    end
end

-- Probe both formats in the selected directory before considering another.
-- A present but invalid descriptor is a hard failure, never a fallback signal.
local function select_descriptor(base_path)
    local dirs = base_path and {base_path} or {
        sdk_root .. "lib", sdk_root, script_dir .. "lib", script_dir .. "../../lib",
        "lib", "loci2d/lib", "client/loci2d/lib", "sdks/love2d/lib",
        "../../sdks/love2d/lib", "proto", "../../proto", "",
    }
    for _, dir in ipairs(dirs) do
        if dir ~= "" and not dir:match("[/\\]$") then dir = dir .. "/" end
        for _, ext in ipairs({"proto", "pb"}) do
            local path = dir .. "game_packets." .. ext
            local data = read_file(path)
            if data then return path, ext, data end
        end
    end
    error("no local game_packets descriptor")
end

-- pb.state(nil) starts a fresh registry. Always restore the host's state,
-- including when parsing, validation, encoding or decoding raises an error.
local function isolated(state, fn, ...)
    local previous = pb.state(state)
    local ok, result = pcall(fn, ...)
    pb.state(previous)
    if not ok then error(result, 0) end
    return result
end

-- protoc.lua registers descriptor.proto on first require. Do not consume a
-- host application's first require inside our private registry.
local bundled_parser
local function text_parser()
    if not bundled_parser then
        local key = prefix:gsub("loci%.$", "") .. "lib.protoc"
        local previous = package.loaded[key]
        local ok, parser = pcall(require, key)
        package.loaded[key] = previous
        if not ok then error(parser, 0) end
        bundled_parser = parser
    end
    if not pb.type("google.protobuf.FileDescriptorSet") then bundled_parser.reload() end
    return bundled_parser
end

local function build(base_path, defaults)
    local path, ext, data = select_descriptor(base_path)
    local parser
    if ext == "proto" then
        parser = text_parser()
        local compiler = parser.new()
        local file = compiler:parse(data, "game_packets.proto")
        assert(file.syntax == "proto3", "expected proto3")
        -- pb.field reports required and optional alike. The text parser
        -- accepts a proto2 required label even with proto3 syntax.
        for _, message in ipairs(file.message_type or {}) do
            for _, field in ipairs(message.field or {}) do
                assert(field.label ~= 2, "required field in proto3")
            end
        end
        data = compiler:compile(data, "game_packets.proto")
    end
    assert(pb.load(data), "invalid descriptor")
    contract.validate(pb)
    pb.option("int64_as_string")
    pb.option("encode_order")
    assert(defaults == "use_default_values" or defaults == "use_default_metatable"
        or defaults == "no_default_values", "unsupported decoder mode")
    pb.option(defaults)

    local state = pb.state()
    local codec = { path = path, defaults = defaults, parser = parser }
    function codec.encode(name, message)
        return isolated(state, pb.encode, name, contract.convert(name, message, true))
    end
    function codec.decode(name, bytes)
        return contract.convert(name, isolated(state, pb.decode, name, bytes), false)
    end
    function codec.field(name, key)
        return unpack(isolated(state, function() return {pb.field(name, key)} end), 1, 7)
    end
    return codec
end

-- Schema requirements are identical for strict and explicit legacy peers.
function schema_module.prepare(base_path, compatibility, defaults)
    if not pb or not pb.state then return false, nil, "native pb.state required" end
    if base_path ~= nil and type(base_path) ~= "string" then
        return false, nil, "invalid base_path"
    end
    if compatibility and compatibility ~= "strict" and compatibility ~= "legacy" then
        return false, nil, "invalid compatibility"
    end
    local ok, candidate = pcall(isolated, nil, build, base_path, defaults or "use_default_values")
    if not ok then return false, nil, candidate end
    return true, candidate, candidate.parser
end

-- Admission keeps the prepared codec on its owner until promotion. Standalone
-- callers of load() retain their original select-and-publish behavior.
function schema_module.activate(codec)
    active = codec
end

function schema_module.load(...)
    local ok, codec, detail = schema_module.prepare(...)
    if ok then schema_module.activate(codec) end
    return ok, codec, detail
end

function schema_module.get_pb()
    return active
end

function schema_module.get_protoc()
    return active and active.parser
end

function schema_module.is_loaded()
    return active ~= nil
end

return schema_module
