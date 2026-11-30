{
  core = builtins.fetchGit {
    url = "https://github.com/ekala-project/corepkgs.git";
    rev = "4cf11da83e5bc43e34dd47a612fe674a2d7af0a3";
  };

  lib = builtins.fetchGit {
    url = "https://github.com/jonringer/nix-lib.git";
    rev = "2c14377c3f3825e2cd5ebf43858ec4aaac5bffde";
  };
}
