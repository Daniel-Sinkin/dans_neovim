local M = {}

local library_name = 'cuQuantumNaturalfPEPSJuliaRewrite.jl'
local clang_extensions = {
  c = true,
  cpp = true,
  cu = true,
  cuh = true,
  h = true,
  hpp = true,
}

local clang_command
local clang_checked = false

local function normalized(path)
  return vim.fs.normalize(vim.fn.fnamemodify(path, ':p'))
end

local function is_below(path, directory)
  return path:sub(1, #directory + 1) == directory .. '/'
end

local function git_root(filename)
  local result = vim.system({
    'git',
    '-C',
    vim.fs.dirname(filename),
    'rev-parse',
    '--show-toplevel',
  }, { text = true }):wait()

  if result.code ~= 0 or not result.stdout then
    return nil
  end

  local root = vim.trim(result.stdout)
  return root ~= '' and normalized(root) or nil
end

local function has_formatter_contract(root)
  return vim.fn.filereadable(root .. '/' .. library_name .. '/.clang-format') == 1
    and vim.fn.filereadable(root .. '/' .. library_name .. '/.JuliaFormatter.toml') == 1
    and vim.fn.filereadable(root .. '/tools/format-env/Project.toml') == 1
    and vim.fn.filereadable(root .. '/tools/format-env/Manifest.toml') == 1
end

function M.context(bufnr)
  bufnr = bufnr == 0 and vim.api.nvim_get_current_buf() or bufnr
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end

  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == '' then
    return nil
  end

  local filename = normalized(name)
  local root = git_root(filename)
  if not root or not has_formatter_contract(root) then
    return nil
  end

  local extension = filename:match('%.([^./]+)$')
  local library_root = root .. '/' .. library_name
  local kind
  if extension and clang_extensions[extension] and is_below(filename, library_root .. '/cuda') then
    kind = 'clang'
  elseif extension == 'jl' and is_below(filename, library_root .. '/src') then
    kind = 'julia'
  end

  if not kind then
    return nil
  end

  return {
    filename = filename,
    kind = kind,
    library_root = library_root,
    root = root,
  }
end

local function pinned_clang(candidate)
  if not candidate or candidate == '' or vim.fn.executable(candidate) ~= 1 then
    return nil
  end

  local result = vim.system({ candidate, '--version' }, { text = true }):wait()
  local output = (result.stdout or '') .. (result.stderr or '')
  if result.code ~= 0 or not output:match('version%s+20%.1%.8') then
    return nil
  end

  local executable = vim.fn.exepath(candidate)
  return executable ~= '' and executable or candidate
end

function M.clang_format_command()
  if clang_checked then
    return clang_command or 'clang-format-20'
  end

  local candidates = { 'clang-format-20', 'clang-format' }
  if vim.env.QNPEPS_CLANG_FORMAT and vim.env.QNPEPS_CLANG_FORMAT ~= '' then
    table.insert(candidates, 1, vim.env.QNPEPS_CLANG_FORMAT)
  end
  for _, candidate in ipairs(candidates) do
    clang_command = pinned_clang(candidate)
    if clang_command then
      clang_checked = true
      return clang_command
    end
  end

  local module_result = vim.system({
    'bash',
    '-lc',
    'module load Clang/20.1.8 >/dev/null 2>&1 && command -v clang-format',
  }, { text = true }):wait()
  if module_result.code == 0 and module_result.stdout then
    local lines = vim.split(vim.trim(module_result.stdout), '\n', { trimempty = true })
    clang_command = pinned_clang(lines[#lines])
  end

  clang_checked = true
  return clang_command or 'clang-format-20'
end

function M.formatters_for(bufnr, kind)
  local context = M.context(bufnr)
  if not context or context.kind ~= kind then
    return {}
  end
  return { kind == 'clang' and 'clang_format_20' or 'juliaformatter_pinned' }
end

function M.manual_options(bufnr)
  return {
    async = true,
    lsp_format = M.context(bufnr) and 'never' or 'fallback',
  }
end

function M.save_options(bufnr)
  local context = M.context(bufnr)
  if context then
    return {
      timeout_ms = context.kind == 'julia' and 15000 or 2000,
      lsp_format = 'never',
    }
  end

  local filetype = vim.bo[bufnr].filetype
  if filetype == 'c' or filetype == 'cpp' or filetype == 'cuda' then
    return { timeout_ms = 1000, lsp_format = 'last' }
  end

  if filetype == 'julia' then
    return { timeout_ms = 3000, lsp_format = 'fallback' }
  end

  if filetype == 'markdown'
    or filetype == 'markdown.mdx'
    or filetype == 'tex'
    or filetype == 'plaintex'
    or filetype == 'bib'
  then
    return nil
  end

  return { timeout_ms = 500, lsp_format = 'fallback' }
end

function M.clang_formatter()
  return {
    command = M.clang_format_command,
    args = { '--style=file', '--assume-filename', '$FILENAME' },
    condition = function(_, context)
      local project = M.context(context.buf)
      return project ~= nil and project.kind == 'clang'
    end,
    stdin = true,
  }
end

function M.julia_formatter()
  return {
    command = 'julia',
    args = function(_, context)
      local project = assert(M.context(context.buf))
      return {
        '--startup-file=no',
        '--project=' .. project.root .. '/tools/format-env',
        '-e',
        'using JuliaFormatter; print(format_text(read(stdin, String); style = DefaultStyle(), indent = 4, margin = 100, always_for_in = true, whitespace_in_kwargs = true, trailing_comma = true))',
      }
    end,
    condition = function(_, context)
      local project = M.context(context.buf)
      return project ~= nil and project.kind == 'julia'
    end,
    stdin = true,
  }
end

return M
