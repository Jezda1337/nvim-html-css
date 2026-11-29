local utils = require "html-css.utils"
local config = require "html-css.config"
local cache = require "html-css.cache"
local fetcher = require "html-css.fetcher"

local uv = vim.uv
local cwd = uv.cwd()

-- TODO
-- if the file e.g index.css while in use was being deleted error occurred

local html_css = {}

---@param opts Config
html_css.setup = function(opts)
    opts = vim.tbl_deep_extend("force", config, opts or {})

    -- manually load everything from plugin runtime
    -- this was the solution for the #44
    vim.cmd("runtime! plugin/**/*.{vim,lua}")

    local project_config_path = cwd .. "/.nvim.lua"
    if utils.file_exists(project_config_path) then
        local src = vim.secure.read(project_config_path)
        if src then
            local chunk, err = loadstring(src, "@" .. project_config_path)
            if chunk then
                local ok, run_err = pcall(chunk)
                if not ok then vim.notify(run_err, vim.log.levels.ERROR) end
            else
                vim.notify(err, vim.log.levels.ERROR)
            end
        end
        local project_config = vim.g.html_css or {}
        opts = vim.tbl_deep_extend("force", opts, project_config)
    end

    vim.api.nvim_create_autocmd({ "BufEnter", "BufWritePre" }, {
        group = vim.api.nvim_create_augroup("html-css", { clear = true }),
        pattern = vim.tbl_map(function(ext)
            return "*." .. ext
        end, opts.enable_on),
        callback = function(args)
            if utils.is_special_buffer(args.buf) then
                return
            end

            require("html-css.lsp").create_client(opts, args.buf)

            local html_data = require("html-css.parsers.html").setup(args.buf)
            local sources = vim.list_extend(html_data.cdn, opts.style_sheets)

            if #sources <= 0 and #html_data.raw_text == 0 then return end

            if #html_data.raw_text > 0 then
                local css_data = { class = {}, id = {}, imports = {} }
                for _, blk in ipairs(html_data.inline) do
                    local d = require("html-css.parsers.css").setup(blk.text, true)
                    for _, list in ipairs({ d.class, d.id }) do
                        for _, item in ipairs(list) do
                            for _, pos in ipairs(item.range and { item.range.start, item.range["end"] } or {}) do
                                if pos.line == 0 then pos.character = pos.character + blk.col end
                                pos.line = pos.line + blk.row
                            end
                        end
                    end
                    vim.list_extend(css_data.class, d.class)
                    vim.list_extend(css_data.id, d.id)
                    vim.list_extend(css_data.imports, d.imports)
                end
                local key = "buffer://" .. args.file
                cache:update(key, css_data)
                local real = vim.api.nvim_buf_get_name(args.buf)
                for _, kind in ipairs({ "classes", "ids" }) do
                    for _, item in ipairs(cache._sources[key][kind]) do
                        item.source_name = real
                    end
                end
                if #css_data.imports > 0 then
                    for _, imp in pairs(css_data.imports) do
                        table.insert(sources, imp)
                    end
                end
                table.insert(sources, "buffer://" .. args.file)
            end

            -- normalize and properly format the paths of local linked files
            for i = #sources, 1, -1 do
                local src = sources[i]
                if utils.is_local(src) and not src:match("^buffer://") then
                    -- Check if this source comes from user configuration (opts.style_sheets)
                    local is_from_config = false
                    for _, config_src in ipairs(opts.style_sheets) do
                        if config_src == src then
                            is_from_config = true
                            break
                        end
                    end

                    -- base_dir is cwd for config, otherwise current file’s folder
                    local base_dir = is_from_config and cwd or vim.fn.expand("%:p:h")
                    local resolved = utils.resolve_path(src, base_dir)

                    if resolved and utils.file_exists(resolved) then
                        sources[i] = resolved
                    else
                        if is_from_config then
                            vim.notify(
                                string.format("[html-css] Configured stylesheet not found: %s", src),
                                vim.log.levels.WARN
                            )
                        end
                        table.remove(sources, i)
                    end
                end
            end
            for _, src in pairs(sources) do
                if src:match("buffer://") then
                    goto continue
                end
                fetcher:fetch(src, args.buf, opts.notify)
                ::continue::
            end
            cache:link_sources(args.buf, sources)
        end,
    })

    vim.api.nvim_create_autocmd("BufDelete", {
        group = vim.api.nvim_create_augroup("html-css-cleanup", { clear = true }),
        callback = function(args)
            cache:cleanup(args.buf)
        end,
    })

    -- Handlers
    vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
        group = vim.api.nvim_create_augroup("html-css-handlers", { clear = true }),
        pattern = vim.tbl_map(function(ext) return "*." .. ext end, opts.enable_on),
        callback = function(args)
            -- this helps with the class/ID names with the dash. `<cword>` doesn't pick that up automatically
            vim.api.nvim_buf_call(args.buf, function()
                vim.opt_local.iskeyword:append("-")
            end)

            if opts.handlers.definition then
                require("html-css.definition").setup(opts.handlers.definition, args.buf)
            end
            if opts.handlers.hover then
                vim.api.nvim_buf_call(args.buf, function()
                    require("html-css.hover").setup(opts.handlers.hover, args.buf)
                end)
            end
        end,
    })

    -- Peek
    if opts.peek.enabled then
        local peek = require("html-css.peek")

        vim.api.nvim_create_user_command("HtmlCssPeek", function()
            local params = vim.lsp.util.make_position_params(0, "utf-8")

            vim.lsp.buf_request(0, "textDocument/definition", params, function(err, result)
                if err or not result or vim.tbl_isempty(result) then
                    return
                end

                local def = result[1]
                local uri = def.uri or def.targetUri
                local range = def.range or def.targetSelectionRange
                local filepath = vim.uri_to_fname(uri)

                peek.open(opts.peek, filepath, range)
            end)
        end, { desc = "html-css: peek CSS source" })
    end
end

return html_css
