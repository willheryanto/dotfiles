function nvim --description 'Run Neovim with the global Node.js toolchain'
    mise exec node@26.7.0 -- nvim $argv
end
