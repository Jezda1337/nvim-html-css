local utils = require "html-css.parsers.utils"
local css = {}
local ts = vim.treesitter

css.lang = "css"
css.query = [[
  ((rule_set
     (selectors
         (class_selector
             (class_name) @class_name)
         ) @class_decl
     (#lua-match? @class_decl "^[.][a-zA-Z0-9_-]+$")
     (#not-has-ancestor? @class_decl "media_statement")
     (block) @class_block
     ))

  ((rule_set
      (block
        (rule_set
         (selectors
             (class_selector
                 (class_name) @class_name)
             ) @class_decl
         (#lua-match? @class_decl "^[.][a-zA-Z0-9_-]+$")
         (block) @class_block
         )
      )
  ))

  ((media_statement
      (block
        (rule_set
         (selectors
             (class_selector
                 (class_name) @class_name)
             ) @class_decl
         (#lua-match? @class_decl "^[.][a-zA-Z0-9_-]+$")
         (block) @class_block
         )
      )
  ) @media_statement)

  ((rule_set
     (selectors
         (id_selector
             (id_name) @id_name)
         ) @id_decl
     (#lua-match? @id_decl "^#[a-zA-Z0-9_-]+")
     (#not-has-ancestor? @id_decl "media_statement")
     (block) @id_block
     ))

  ((rule_set
      (block
        (rule_set
         (selectors
             (id_selector
                 (id_name) @id_name)
             ) @id_decl
         (#lua-match? @id_decl "^#[a-zA-Z0-9_-]+")
         (block) @id_block
         )
      )
  ))

  ((media_statement
      (block
        (rule_set
         (selectors
             (id_selector
                 (id_name) @id_name)
             ) @id_decl
         (#lua-match? @id_decl "^#[a-zA-Z0-9_-]+")
         (block) @id_block
         )
      )
  ) @media_statement)

  (rule_set (selectors) @selectors (block) @block)

  ((stylesheet
     (import_statement
       (string_value (_) @value)
       (#not-lua-match? @value "^tailwind")
       (#not-lua-match? @value "^tw%-"))))
  ((stylesheet
     (import_statement
       (call_expression (function_name)
         (arguments (string_value (_) @value)
           (#not-lua-match? @value "^tailwind")
           (#not-lua-match? @value "^tw%-"))))))
]]

local function media_of(node, src)
    local p = node:parent()
    while p do
        if p:type() == "media_statement" then
            local parts = {}
            for child in p:iter_children() do
                if child:type() ~= "block" then
                    local t = ts.get_node_text(child, src)
                    if t ~= "@media" then table.insert(parts, t) end
                end
            end
            return vim.trim(table.concat(parts, " "))
        end
        p = p:parent()
    end
end

local function find_names(node, out)
    for child in node:iter_children() do
        local t = child:type()
        if t == "class_name" or t == "id_name" then table.insert(out, child) end
        find_names(child, out)
    end
end

css.setup = function(stdout, withLocation)
    local root, query = utils.string_parse(css.lang, css.query, stdout)
    local css_data = { imports = {}, class = {}, id = {} }

    for _, match in query:iter_matches(root, stdout, 0, -1, { all = true }) do
        local sel, block
        for id, nodes in pairs(match) do
            local name = query.captures[id]
            if name == "selectors" then sel = nodes[1]
            elseif name == "block" then block = nodes[1]
            elseif name == "value" then table.insert(css_data.imports, ts.get_node_text(nodes[1], stdout)) end
        end

        if sel and block then
            local block_text = ts.get_node_text(block, stdout)
            local media = media_of(sel, stdout)
            local names, seen = {}, {}
            find_names(sel, names)
            for _, n in ipairs(names) do
                local label = ts.get_node_text(n, stdout)
                local kind = n:type() == "class_name" and "class" or "id"
                if not seen[kind .. label] then
                    seen[kind .. label] = true
                    local sr, sc, er, ec = n:range()
                    table.insert(css_data[kind], {
                        type = kind, label = label, block = block_text, media = media, kind = 13,
                        range = withLocation and {
                            start = { line = sr, character = sc },
                            ["end"] = { line = er, character = ec },
                        } or nil,
                    })
                end
            end
        end
    end

    return css_data
end

return css
