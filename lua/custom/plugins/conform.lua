local qnpeps_format = require 'custom.qnpeps_format'

-- Autoformat. The Qnpeps rewrite uses its repository-pinned formatters while
-- other projects retain their language-server fallback.
return {
  'stevearc/conform.nvim',
  event = { 'BufWritePre' },
  cmd = { 'ConformInfo' },
  keys = {
    {
      '<leader>f',
      function()
        require('conform').format(qnpeps_format.manual_options(0))
      end,
      mode = '',
      desc = '[F]ormat buffer',
    },
  },
  opts = {
    notify_on_error = false,
    format_on_save = qnpeps_format.save_options,
    formatters_by_ft = {
      c = function(bufnr)
        return qnpeps_format.formatters_for(bufnr, 'clang')
      end,
      cpp = function(bufnr)
        return qnpeps_format.formatters_for(bufnr, 'clang')
      end,
      cuda = function(bufnr)
        return qnpeps_format.formatters_for(bufnr, 'clang')
      end,
      julia = function(bufnr)
        return qnpeps_format.formatters_for(bufnr, 'julia')
      end,
      lua = { 'stylua' },
    },
    formatters = {
      clang_format_20 = qnpeps_format.clang_formatter(),
      juliaformatter_pinned = qnpeps_format.julia_formatter(),
    },
  },
}
