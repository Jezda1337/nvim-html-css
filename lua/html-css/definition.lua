local cache = require "html-css.cache"
local ts = vim.treesitter

local definition = {}

---@return boolean
---@param word string
local function get_selector(word)
    local node = ts.get_node()
    local bufnr = vim.api.nvim_get_current_buf()

    local selectors = nil
    local context = nil

    while node do
        if node:type() == "attribute" or node:type() == "jsx_attribute" then
            local attr_name = ts.get_node_text(node:child(0), 0)
            if attr_name == "class" or attr_name == "className" then
                context = "class"
                break
            elseif attr_name == "id" then
                context = "id"
                break
            end
        end
        node = node:parent()
    end

    if context == "id" then
        selectors = cache:get_ids(bufnr)
    elseif context == "class" then
        selectors = cache:get_classes(bufnr)
    elseif context == nil then
        return false
    end

    if selectors ~= nil then
        local matches = {}
        for _, item in pairs(selectors) do
            if item.label == word and item.range then
                table.insert(matches, item)
            end
        end

        if #matches == 1 then
            local item = matches[1]
            vim.lsp.util.show_document({
                uri = vim.uri_from_fname(item.source_name),
                range = item.range,
                focus = true,
            }, "utf-32")
            return true
        elseif #matches > 1 then
            vim.ui.select(matches, {
                prompt = "Select Definition for " .. word .. ":",
                format_item = function(item)
                    local src = vim.fn.fnamemodify(item.source_name, ":t")
                    local extra = item.media and (" [" .. item.media .. "]") or ""
                    return string.format("%s:%d%s", src, item.range.start.line + 1, extra)
                end,
            }, function(choice)
                if choice then
                    vim.lsp.util.show_document({
                        uri = vim.uri_from_fname(choice.source_name),
                        range = choice.range,
                        focus = true,
                    }, "utf-32")
                end
            end)
            return true
        end
    end

    return false
end

---@param opts Definition
---@param bufnr integer
function definition.setup(opts, bufnr)
    bufnr = bufnr or 0
    vim.keymap.set("n", opts.bind, function()
        local word = vim.fn.expand("<cword>")

        if not get_selector(word) then
            if #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/definition" }) > 0 then
                vim.lsp.buf.definition()
            else
                vim.notify("html-css: no definition info for " .. word, vim.log.levels.INFO)
            end
        end
    end, { silent = true, buffer = bufnr, desc = "html-css: definition" })
end

return definition
