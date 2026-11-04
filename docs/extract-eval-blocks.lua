-- Pandoc custom writer outputting, as a JSON list of strings, the content of
-- all nix code blocks found between <!-- eval --> and <!-- /eval --> markers.
function Writer(doc, opts)
  local blocks, inEval = {}, false
  for _, block in ipairs(doc.blocks) do
    if block.t == "RawBlock" and block.format == "html" then
      local text = block.text:match("^%s*(.-)%s*$")
      if text == "<!-- eval -->" then
        inEval = true
      elseif text == "<!-- /eval -->" then
        inEval = false
      end
    elseif inEval and block.t == "CodeBlock" and block.classes[1] == "nix" then
      table.insert(blocks, block.text)
    end
  end
  return pandoc.json.encode(blocks)
end
