-- Markdown → HTML（純粋な Lua。ylog が書く範囲だけ: 見出し・段落・リスト・チェック・引用・コード・区切り・画像・リンク・強調）。
--   opts.img(src) → 画像の src の置き換え（data: URI など）。nil を返せばそのまま。
--   opts.title    → <title> と先頭の見出し
local M = {}

local function esc(s)
  return (s:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'):gsub('"', '&quot;'))
end
M.esc = esc

local function inline(s, opts)
  local keep = {}
  local function hold(html) keep[#keep + 1] = html; return '\1' .. #keep .. '\2' end
  local function img(src, alt, width)
    local r = opts.img and opts.img(src) or src
    local w = width and (' style="max-width:' .. width .. '%"') or ''
    return hold('<img src="' .. esc(r) .. '" alt="' .. esc(alt or '') .. '"' .. w .. '>')
  end
  -- <img src="…" width="50%">
  s = s:gsub('<img([^>]*)>', function(attrs)
    local src = attrs:match('src="([^"]*)"') or attrs:match("src='([^']*)'")
    if not src then return '' end
    return img(src, attrs:match('alt="([^"]*)"'), attrs:match('width="(%d+)%%"'))
  end)
  s = s:gsub('!%[([^%]]*)%]%(([^%)]*)%)', function(alt, src) return img(src, alt) end)
  s = s:gsub('`([^`]+)`', function(c) return hold('<code>' .. esc(c) .. '</code>') end)
  s = s:gsub('%[([^%]]*)%]%(([^%)]*)%)', function(text, url)
    if url:match('^https?://') then return hold('<a href="' .. esc(url) .. '">' .. esc(text) .. '</a>') end
    return hold('<span class="link">' .. esc(text) .. '</span>') -- ノートへのリンク（書き出した HTML では飛べない）
  end)
  s = esc(s)
  s = s:gsub('%*%*([^*]+)%*%*', '<strong>%1</strong>'):gsub('__([^_]+)__', '<strong>%1</strong>')
  s = s:gsub('%*([^*%s][^*]*)%*', '<em>%1</em>')
  s = s:gsub('(https?://[^%s<]+)', function(u) return '<a href="' .. u .. '">' .. u .. '</a>' end)
  for _ = 1, 3 do s = s:gsub('\1(%d+)\2', function(i) return keep[tonumber(i)] end) end
  return s
end

local CSS = [[
body{font-family:system-ui,"Hiragino Sans","Noto Sans JP",sans-serif;max-width:760px;margin:2rem auto;padding:0 1rem;line-height:1.75;color:#222}
h1,h2,h3{line-height:1.3} h2{margin-top:2.2rem;border-bottom:1px solid #ddd;padding-bottom:.2rem}
.src{color:#888;font-size:.85rem;margin:-.4rem 0 .8rem} img{max-width:100%;height:auto;border-radius:4px}
code{background:#f3f3f3;padding:.1em .3em;border-radius:3px} pre{background:#f3f3f3;padding:.8rem;overflow:auto;border-radius:4px}
pre code{background:none;padding:0} blockquote{margin:.8rem 0;padding:.1rem 1rem;border-left:3px solid #ccc;color:#555}
ul{padding-left:1.4rem} li.todo{list-style:none;margin-left:-1.2rem} .link{color:#2a6f97} hr{border:0;border-top:1px solid #ddd;margin:2rem 0}
]]

--- lines（Markdown の行）→ 本文の HTML（<html> は付けない）
function M.body(lines, opts)
  opts = opts or {}
  local out = {}
  local i, n = 1, #lines
  local para = {}
  local function flush_para()
    if #para > 0 then
      local t = {}
      for _, l in ipairs(para) do t[#t + 1] = inline(l, opts) end
      out[#out + 1] = '<p>' .. table.concat(t, '<br>\n') .. '</p>'
      para = {}
    end
  end
  while i <= n do
    local l = lines[i]
    if l:match('^```') then
      flush_para()
      local code = {}
      i = i + 1
      while i <= n and not lines[i]:match('^```') do code[#code + 1] = esc(lines[i]); i = i + 1 end
      out[#out + 1] = '<pre><code>' .. table.concat(code, '\n') .. '</code></pre>'
    elseif not l:match('%S') then
      flush_para()
    elseif l:match('^#+%s') or l:match('^#+$') then
      flush_para()
      local h, text = l:match('^(#+)%s*(.-)%s*$')
      local lv = math.min(#h, 6)
      out[#out + 1] = ('<h%d>%s</h%d>'):format(lv, inline(text, opts), lv)
    elseif l:match('^%-%-%-+%s*$') then
      flush_para()
      out[#out + 1] = '<hr>'
    elseif l:match('^>') then
      flush_para()
      local q = {}
      while i <= n and lines[i]:match('^>') do q[#q + 1] = inline((lines[i]:gsub('^> ?', '')), opts); i = i + 1 end
      i = i - 1
      out[#out + 1] = '<blockquote>' .. table.concat(q, '<br>\n') .. '</blockquote>'
    elseif l:match('^%s*[-*+] ') or l:match('^%s*%d+[.)] ') then
      flush_para()
      local items = {}
      local ordered = l:match('^%s*%d+[.)] ') ~= nil
      while i <= n and (lines[i]:match('^%s*[-*+] ') or lines[i]:match('^%s*%d+[.)] ')) do
        local indent, rest = lines[i]:match('^(%s*)[-*+%d.)]+ (.*)$')
        local box, text = rest:match('^%[([ xX])%] (.*)$')
        local li
        if box then
          li = ('<li class="todo"%s><input type="checkbox" disabled%s> %s</li>'):format(
            #indent > 0 and (' style="margin-left:' .. (#indent * 0.6) .. 'rem"') or '', box ~= ' ' and ' checked' or '', inline(text, opts))
        else
          li = ('<li%s>%s</li>'):format(#indent > 0 and (' style="margin-left:' .. (#indent * 0.6) .. 'rem"') or '', inline(rest, opts))
        end
        items[#items + 1] = li
        i = i + 1
      end
      i = i - 1
      local tag = ordered and 'ol' or 'ul'
      out[#out + 1] = '<' .. tag .. '>\n' .. table.concat(items, '\n') .. '\n</' .. tag .. '>'
    else
      para[#para + 1] = l
    end
    i = i + 1
  end
  flush_para()
  return table.concat(out, '\n')
end

--- 1つの HTML（CSS 込み）にする
function M.document(lines, opts)
  opts = opts or {}
  return '<!DOCTYPE html>\n<html lang="ja"><head><meta charset="utf-8">\n<meta name="viewport" content="width=device-width,initial-scale=1">\n<title>'
    .. esc(opts.title or 'ylog') .. '</title>\n<style>' .. CSS .. '</style></head><body>\n'
    .. M.body(lines, opts) .. '\n</body></html>\n'
end

return M
