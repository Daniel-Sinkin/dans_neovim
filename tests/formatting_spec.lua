-- Repository-pinned formatter routing and LSP exclusion contract.

local Format = require 'custom.qnpeps_format'

local pass, fail, failures = 0, 0, {}

local function eq(description, actual, expected)
  if vim.deep_equal(actual, expected) then
    pass = pass + 1
  else
    fail = fail + 1
    failures[#failures + 1] = string.format(
      'FAIL  %s\n        exp: %s\n        got: %s',
      description,
      vim.inspect(expected),
      vim.inspect(actual)
    )
  end
end

local function ok(description, condition)
  eq(description, not not condition, true)
end

local root = vim.fn.tempname()
local library = root .. '/cuQuantumNaturalfPEPSJuliaRewrite.jl'
vim.fn.mkdir(library .. '/cuda', 'p')
vim.fn.mkdir(library .. '/src', 'p')
vim.fn.mkdir(root .. '/deliverables', 'p')
vim.fn.mkdir(root .. '/tools/format-env', 'p')
vim.fn.writefile({ 'BasedOnStyle: LLVM' }, library .. '/.clang-format')
vim.fn.writefile({ 'indent = 4' }, library .. '/.JuliaFormatter.toml')
vim.fn.writefile({ '[deps]' }, root .. '/tools/format-env/Project.toml')
vim.fn.writefile({ 'manifest_format = "2.0"' }, root .. '/tools/format-env/Manifest.toml')
vim.fn.system({ 'git', 'init', '-q', root })
eq('temporary formatter fixture is a Git worktree', vim.v.shell_error, 0)

local function buffer(path, filetype)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(bufnr, path)
  vim.bo[bufnr].filetype = filetype
  return bufnr
end

local cuda_path = library .. '/cuda/probe.cu'
local header_path = library .. '/cuda/probe.h'
local julia_path = library .. '/src/probe.jl'
local excluded_path = root .. '/deliverables/probe.cpp'
local cuda = buffer(cuda_path, 'cuda')
local header = buffer(header_path, 'c')
local julia = buffer(julia_path, 'julia')
local excluded = buffer(excluded_path, 'cpp')

local cuda_context = Format.context(cuda)
eq('CUDA source resolves the repository root', cuda_context and cuda_context.root, vim.fs.normalize(root))
eq('CUDA source selects the pinned Clang route', cuda_context and cuda_context.kind, 'clang')
eq('C header selects the pinned Clang route', Format.context(header).kind, 'clang')
eq('Julia source selects the pinned JuliaFormatter route', Format.context(julia).kind, 'julia')
eq('non-shipped source is outside the formatter contract', Format.context(excluded), nil)

eq('CUDA receives only the pinned Clang formatter', Format.formatters_for(cuda, 'clang'), { 'clang_format_20' })
eq('Julia receives only the pinned Julia formatter', Format.formatters_for(julia, 'julia'), { 'juliaformatter_pinned' })
eq('excluded C++ source receives no repository formatter', Format.formatters_for(excluded, 'clang'), {})

eq('save-time CUDA formatting disables LSP formatting', Format.save_options(cuda).lsp_format, 'never')
eq('save-time Julia formatting disables LSP formatting', Format.save_options(julia).lsp_format, 'never')
eq('explicit CUDA formatting disables LSP formatting', Format.manual_options(cuda).lsp_format, 'never')
eq('ordinary C++ retains LSP formatting', Format.save_options(excluded).lsp_format, 'last')
eq('ordinary explicit formatting retains LSP fallback', Format.manual_options(excluded).lsp_format, 'fallback')

local conform = require 'conform'
eq('Conform binds C headers to the scoped formatter selector', conform.formatters_by_ft.c(header), { 'clang_format_20' })
eq('Conform binds CUDA to the scoped formatter selector', conform.formatters_by_ft.cuda(cuda), { 'clang_format_20' })
eq('Conform binds Julia to the scoped formatter selector', conform.formatters_by_ft.julia(julia), { 'juliaformatter_pinned' })

local clang_config = assert(conform.get_formatter_config('clang_format_20', cuda))
local clang_context = { buf = cuda, filename = cuda_path, dirname = vim.fs.dirname(cuda_path) }
eq('Clang receives the repository style-discovery arguments', clang_config.args, { '--style=file', '--assume-filename', '$FILENAME' })
ok('Clang formatter condition accepts shipped CUDA', clang_config:condition(clang_context))
ok(
  'Clang formatter condition rejects excluded C++',
  not clang_config:condition({ buf = excluded, filename = excluded_path, dirname = vim.fs.dirname(excluded_path) })
)

local clang = clang_config:command(clang_context)
if vim.fn.executable(clang) == 1 then
  local version = vim.system({ clang, '--version' }, { text = true }):wait()
  ok('resolved Clang formatter is version 20.1.8', version.code == 0 and (version.stdout or ''):match('version%s+20%.1%.8'))
else
  eq('missing pinned Clang reports its versioned executable name', clang, 'clang-format-20')
end

local julia_config = assert(conform.get_formatter_config('juliaformatter_pinned', julia))
local julia_context = { buf = julia, filename = julia_path, dirname = vim.fs.dirname(julia_path) }
local julia_args = julia_config:args(julia_context)
eq('Julia formatter disables startup files', julia_args[1], '--startup-file=no')
eq('Julia formatter uses the repository-pinned project', julia_args[2], '--project=' .. vim.fs.normalize(root) .. '/tools/format-env')
ok('Julia formatter restates the configured margin', julia_args[4]:find('margin = 100', 1, true))
ok('Julia formatter restates trailing commas', julia_args[4]:find('trailing_comma = true', 1, true))
ok('Julia formatter condition accepts shipped Julia', julia_config:condition(julia_context))

for _, bufnr in ipairs({ cuda, header, julia, excluded }) do
  vim.api.nvim_buf_delete(bufnr, { force = true })
end
vim.fn.delete(root, 'rf')

local report = { string.format('formatting_spec: %d passed, %d failed', pass, fail) }
vim.list_extend(report, failures)
print(table.concat(report, '\n'))
