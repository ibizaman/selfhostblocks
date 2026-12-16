# Taken nearly verbatim from https://github.com/nix-community/home-manager/pull/4673
# Read these docs online at https://shb.skarabox.com.
{
  pkgs,
  buildPackages,
  lib,
  nmdsrc,
  stdenv,
  documentation-highlighter,
  nixos-render-docs,

  release,
  allModules,

  version ? builtins.readFile ../VERSION,
  substituteVersionIn,

  modules,
}:

let
  shbPath = toString ./..;

  gitHubDeclaration =
    user: repo: subpath:
    let
      urlRef = "main";
      end = if subpath == "" then "" else "/" + subpath;
    in
    {
      url = "https://github.com/${user}/${repo}/blob/${urlRef}${end}";
      name = "<${repo}${end}>";
    };

  ghRoot = (gitHubDeclaration "ibizaman" "selfhostblocks" "").url;

  buildOptionsDocs =
    {
      modules,
      filterOptionPath ? null,
    }:
    args:
    let
      config = {
        _module.check = false;
        _module.args = { };
        system.stateVersion = "22.11";
      };

      utils = import "${pkgs.path}/nixos/lib/utils.nix" {
        inherit config lib;
        pkgs = null;
      };

      eval = lib.evalModules {
        inherit modules;

        specialArgs = {
          inherit utils;
        };
      };

      options = lib.setAttrByPath filterOptionPath (lib.getAttrFromPath filterOptionPath eval.options);
    in
    buildPackages.nixosOptionsDoc (
      {
        inherit options;

        transformOptions =
          opt:
          opt
          // {
            # Clean up declaration sites to not refer to the Home Manager
            # source tree.
            declarations = map (
              decl:
              gitHubDeclaration "ibizaman" "selfhostblocks" (
                lib.removePrefix "/" (lib.removePrefix shbPath (toString decl))
              )
            ) opt.declarations;
          };
      }
      // builtins.removeAttrs args [ "includeModuleSystemOptions" ]
    );

  scrubbedModule = {
    _module.args.pkgs = lib.mkForce (nmd.scrubDerivations "pkgs" pkgs);
    _module.check = false;
  };

  allOptionsDocs =
    paths:
    (buildOptionsDocs
      {
        modules = paths ++ allModules ++ [ scrubbedModule ];
        filterOptionPath = [ "shb" ];
      }
      {
        variablelistId = "selfhostblocks-options";
      }
    ).optionsJSON;

  individualModuleOptionsDocs =
    filterOptionPath: paths:
    (buildOptionsDocs
      {
        modules = paths ++ [ scrubbedModule ];
        inherit filterOptionPath;
      }
      {
        variablelistId = "selfhostblocks-options";
      }
    ).optionsJSON;

  nmd = import nmdsrc {
    inherit lib pkgs;
  };

  outputPath = "share/doc/selfhostblocks";

  manpage-urls = pkgs.writeText "manpage-urls.json" "{}";

  nixos-render-docs-patched = pkgs.writeShellApplication {
    name = "nixos-render-docs";
    runtimeInputs = [ nixos-render-docs ];
    text = ''
      TEMP_DIR=$(mktemp -d); trap 'rm -rf "$TEMP_DIR"' EXIT
      cp -r ${nixos-render-docs}/${pkgs.python3.sitePackages}/nixos_render_docs "$TEMP_DIR/"
      chmod -R +w "$TEMP_DIR"
      cat ${./sidebar-open-patch.py} >> "$TEMP_DIR/nixos_render_docs/__init__.py"
      export PYTHONPATH="$TEMP_DIR:''${PYTHONPATH:-}"
      nixos-render-docs "$@"
    '';
  };
in
stdenv.mkDerivation {
  name = "self-host-blocks-manual";

  nativeBuildInputs = [ nixos-render-docs-patched ];

  # We include the parent so we get the documentation inside the root
  # modules/ and demo/ folders.
  src = ./..;

  buildPhase = ''
    cd docs

    mkdir -p demo
    cp -t . -r ../demo
    cp -t . -r ../modules

    mkdir -p out/media

    # Use the nixpkgs manual's assets to match nixos-render-docs' HTML structure.
    cp ${pkgs.path}/doc/style.css out/style.css
    cp ${./custom.css} out/custom.css
    cp ${./heading-links.js} out/heading-links.js
    # Keep the staged directory writable for installPhase's cross-filesystem move.
    cp -r --no-preserve=mode ${documentation-highlighter} out/highlightjs
    cp "${pkgs.roboto.src}/web/Roboto[ital,wdth,wght].ttf" out/Roboto.ttf

  ''
  + lib.concatStringsSep "\n" (
    map (m: ''
      substituteInPlace ${m} --replace-fail '@VERSION@' ${version}
    '') substituteVersionIn
  )
  + ''
    substituteInPlace ./options.md \
      --replace-fail \
        '@OPTIONS_JSON@' \
        ${
          allOptionsDocs [
            (pkgs.path + "/nixos/modules/services/misc/forgejo.nix")
          ]
        }/share/doc/nixos/options.json
  ''
  + lib.concatStringsSep "\n" (
    lib.mapAttrsToList (
      name: cfg':
      let
        cfg = if builtins.isAttrs cfg' then cfg' else { module = cfg'; };
        module = if builtins.isList cfg.module then cfg.module else [ cfg.module ];
        optionRoot =
          cfg.optionRoot or [
            "shb"
            (lib.last (lib.splitString "/" name))
          ];
      in
      ''
        ${pkgs.python3.interpreter} ${./split-options.py} \
          ./modules/${name}/docs/default.md \
          ${individualModuleOptionsDocs optionRoot module}/share/doc/nixos/options.json \
          ${lib.concatStringsSep "." optionRoot}
      ''
    ) modules
  )
  + ''
    find . -name "*.md" -print0 | \
      while IFS= read -r -d ''' f; do
        substituteInPlace "''${f}" \
          --replace-quiet \
            '@REPO@' \
            "${ghRoot}" 2>/dev/null
      done

    nixos-render-docs manual html \
      --manpage-urls ${manpage-urls} \
      --media-dir media \
      --revision ${lib.trivial.revisionWithDefault release} \
      --stylesheet style.css \
      --stylesheet highlightjs/mono-blue.css \
      --stylesheet custom.css \
      --script ./highlightjs/highlight.pack.js \
      --script ./highlightjs/loader.js \
      --script ./heading-links.js \
      --sidebar-depth 4 \
      --no-navheader \
      manual.md \
      out/index.html
  '';

  installPhase = ''
    dest="$out/${outputPath}"
    mkdir -p "$(dirname "$dest")"
    mv out "$dest"
    mkdir -p $out/nix-support/
    echo "doc manual $dest index.html" >> $out/nix-support/hydra-build-products
  '';
}
