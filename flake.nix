{
  description = "Run declarative NixOS containers without full system rebuilds";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs =
    {
      self,
      nixpkgs,
    }@inputs:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      eachSupportedSystem =
        # This function avoids the flake-utils dependency. It could be simpler with
        # nixpkgs.lib.genAttrs, but that would cause a breaking change for anyone
        # that depend on lib.eachSupportedSystem, which is used in docs and examples.
        f:
        builtins.foldl' (
          outputs: system:
          outputs
          // builtins.mapAttrs (name: value: (outputs.${name} or { }) // { ${system} = value; }) (f system)
        ) { } supportedSystems;
      pkg = pkgs: pkgs.callPackage ./. { pkgSrc = ./.; };
    in
    {
      nixosModules.default =
        { pkgs, ... }:
        {
          environment.systemPackages = [ (pkg pkgs) ];
          boot.extraSystemdUnitPaths = [ "/etc/systemd-mutable/system" ];
        };
      overlays.default = final: prev: { extra-container = pkg final; };

      lib = {
        inherit supportedSystems eachSupportedSystem;

        buildContainers =
          {
            system,
            config,
            nixpkgs ? inputs.nixpkgs,
            # Deprecated, see `evalContainers`
            legacyInstallDirs ? false,
            addRunner ? true,
          }:
          let
            extra-container = self.packages.${system}.default;
            containers = self.lib.evalContainers {
              inherit
                system
                config
                nixpkgs
                legacyInstallDirs
                ;
            };
            etc = containers.config.system.build.etc;
            withRunner = etc.overrideAttrs (old: {
              name = "container";
              buildCommand =
                old.buildCommand
                + "\n"
                + ''
                  install -D -m700 <(printf '${''
                    #!/usr/bin/env bash
                    EXTRA_CONTAINER_ETC=%s exec ${extra-container}/bin/extra-container "$@"
                  ''}' "$out") $out/bin/container
                '';
            });
          in
          (if addRunner then withRunner else etc)
          // {
            inherit (containers) config;
            inherit (containers.config) containers;
          };

        evalContainers =
          {
            system,
            config,
            nixpkgs ? inputs.nixpkgs,
            # Deprecated. Only accepted so that callers that pass `false` keep working.
            legacyInstallDirs ? false,
          }:
          assert nixpkgs.lib.assertMsg (!legacyInstallDirs) ''
            extra-container: `legacyInstallDirs = true` is no longer supported. Container hosts need NixOS 22.05 or later.
          '';
          import ./eval-config.nix {
            inherit system;
            nixosPath = nixpkgs + "/nixos";
            systemConfig = config;
          };
      };

    }
    // (eachSupportedSystem (
      system:
      let
        pkgs = import nixpkgs { inherit system; };
        inherit (nixpkgs) lib;
      in
      rec {
        packages.default = pkg pkgs;

        # This dev shell provides the extra-container package built from this flake's source.
        devShells.default =
          let
            # Extra PATH, as defined in ./default.nix
            path = lib.makeBinPath [
              pkgs.openssh
              pkgs.e2fsprogs
              self.packages.${system}.default
            ];
          in
          pkgs.stdenv.mkDerivation {
            name = "shell";
            nativeBuildInputs = [
              pkgs.just
              pkgs.python3
            ];

            shellHook = ''
              PATH="${path}''${PATH:+:}$PATH"

              # Use the pinned nixpkgs for building containers when running `extra-container`
              export NIX_PATH="nixpkgs=${nixpkgs}''${NIX_PATH:+:}$NIX_PATH"

              # See comment in ./extra-container for an explanation
              export LOCALE_ARCHIVE=${pkgs.glibcLocales}/lib/locale/locale-archive
            '';
          };

        packages = {
          # Run a basic extra-container test in a NixOS VM
          test =
            let
              readmeExample = ./examples/readme/example.sh;
              readmeDemoConfig = import ./examples/readme/container.nix;
            in
            pkgs.testers.nixosTest {
              name = "extra-container";

              nodes.machine =
                { config, pkgs, ... }:
                {
                  imports = [ self.nixosModules.default ];
                  # Used by testScript to run commands in containers and the README example
                  environment.systemPackages = [
                    pkgs.nixos-container
                    pkgs.curl
                  ];
                  environment.etc."readme-example/example.sh".source = readmeExample;
                  environment.etc."readme-example/shims.sh".source = ./util/readme-shims.sh;
                  # Remove e2fsprogs (chattr), which systems with systemd in stage 1 and no
                  # ext filesystems lack (issue #4)
                  system.fsPackages = lib.mkForce [ ];
                  # Evaluating the container system needs 1024. Below 1200, boot fails with
                  #   'agetty[817]: failed to open credentials directory'
                  virtualisation.memorySize = 1200;
                  nix.nixPath = [ "nixpkgs=${nixpkgs}" ];
                  system.stateVersion = config.system.nixos.release;
                  # Pre-build the containers used by testScript
                  system.extraDependencies =
                    let
                      buildContainer =
                        systemConfig:
                        (import ./eval-config.nix {
                          nixosPath = "${nixpkgs}/nixos";
                          inherit system systemConfig;
                        }).config.system.build.etc;
                    in
                    [
                      (buildContainer {
                        containers.test.config.environment.etc.testFile.text = "testSuccess";
                      })
                      (buildContainer {
                        containers.test.extra.hostNixDaemon = true;
                      })
                      # privateUsers can't be tested here: it requires idmapped mounts of
                      # /nix/store, which the VM's overlayfs store doesn't support
                      (buildContainer {
                        containers.test.extra.overlayStore.enable = true;
                      })
                      (buildContainer readmeDemoConfig)
                    ];
                };

              testScript = ''
                # The README example. Issue #4: `destroy` failed to remove the container dir
                # on systems without chattr
                machine.fail("command -v chattr")
                machine.succeed(
                  "bash -euo pipefail -c 'source /etc/readme-example/shims.sh; source /etc/readme-example/example.sh'"
                )
                machine.fail("extra-container list | grep -x demo")
                machine.fail("test -e /var/lib/nixos-containers/demo")

                config = '{ containers.test.config.environment.etc.testFile.text = "testSuccess"; }'
                output = machine.succeed(
                  f"extra-container shell -E '{config}' --run c cat /etc/testFile"
                )
                assert "testSuccess" in output, f"Test failed. Output:\n{output}"

                # The host nix daemon socket is masked by default
                storeInfo = "nix --extra-experimental-features nix-command store info --json --store daemon"
                status, output = machine.execute(f"extra-container shell -E '{config}' --run c {storeInfo}")
                assert status != 0, f"Host nix daemon reachable by default. Output:\n{output}"
                output = machine.succeed(
                  f"extra-container shell -E '{config}' --run c ls -A /nix/var/nix/daemon-socket"
                )
                assert "socket" not in output, f"Host nix daemon socket visible. Output:\n{output}"

                # Option `extra.hostNixDaemon` exposes the socket
                daemonConfig = '{ containers.test.extra.hostNixDaemon = true; }'
                output = machine.succeed(f"extra-container shell -E '{daemonConfig}' --run c {storeInfo}")
                assert "\"trusted\"" in output, f"Host nix daemon not reachable. Output:\n{output}"

                # Option `extra.overlayStore`
                import time
                def run(cmd):
                  return machine.succeed(f"nixos-container run test -- {cmd}").strip()

                # A host store path that is not part of the container config
                machine.succeed(
                  "echo 'derivation { name = \"host-dep\"; system = builtins.currentSystem; "
                  + "builder = \"/bin/sh\"; args = [ \"-c\" \"echo host-dep > $out\" ]; }' > /root/x.nix"
                )
                hostDep = machine.succeed("nix-build /root/x.nix -o /root/x").strip()

                overlayConfig = '{ containers.test.extra.overlayStore.enable = true; }'
                machine.succeed(f"extra-container create -E '{overlayConfig}' --start")
                containerRoot = "/var/lib/nixos-containers/test"

                # Build a path in the container that depends on the host store path.
                # The build records whether it runs in the nix sandbox, where /etc/os-release
                # doesn't exist. The sandbox is disabled in containers (see eval-config.nix).
                machine.succeed(
                  "echo 'derivation { name = \"overlay-test\"; system = builtins.currentSystem; "
                  + f"builder = \"/bin/sh\"; dep = builtins.storePath \"{hostDep}\"; "
                  + "args = [ \"-c\" \"test -e /etc/os-release && s=no || s=yes; echo $dep sandbox=$s > $out\" ]; }' "
                  + f"> {containerRoot}/root/y.nix"
                )
                built = run("nix-build /root/y.nix -o /root/y")
                output = run(f"cat {built}")
                assert output == f"{hostDep} sandbox=no", f"Unexpected build output: {output}"

                # The build output is only in the container's upper layer
                machine.fail(f"test -e {built}")
                machine.fail(f"nix-store --query --hash {built}")
                machine.succeed(f"test -e {containerRoot}/nix/.overlay/upper/{built.removeprefix('/nix/store/')}")

                # GC roots for host store paths used by the container
                hostRoots = "/nix/var/nix/gcroots/per-container/test/extra-container-overlay"
                machine.succeed("rm /root/x")
                start = time.monotonic()
                run("systemctl start extra-container-sync-gcroots.service")
                duration = time.monotonic() - start
                props = run(
                  "systemctl show -p ExecMainStartTimestampMonotonic -p ExecMainExitTimestampMonotonic "
                  + "--value extra-container-sync-gcroots.service"
                ).split()
                serviceDuration = (int(props[1]) - int(props[0])) / 1e6
                rooted = run("journalctl -o cat -u extra-container-sync-gcroots.service --grep Rooted")
                print(f"GC roots sync: {serviceDuration:.2f}s (with nixos-container run: {duration:.2f}s), {rooted}")
                machine.succeed(f"test -L {hostRoots}/{hostDep.removeprefix('/nix/store/')}")
                machine.fail(f"nix-store --delete {hostDep}")
                assert run(f"cat {built}").startswith(hostDep)

                # Destroy removes the upper layer and the GC roots
                machine.succeed("extra-container destroy test")
                machine.fail(f"test -e {containerRoot}")
                machine.fail(f"test -e {hostRoots}")
                machine.succeed(f"nix-store --delete {hostDep}")
              '';
            };

          # Used by apps.vm
          vm =
            (import "${nixpkgs}/nixos" {
              inherit system;
              configuration =
                { config, modulesPath, ... }:
                {
                  imports = [
                    self.nixosModules.default
                    "${modulesPath}/virtualisation/qemu-vm.nix"
                  ];
                  virtualisation.graphics = false;
                  services.getty.autologinUser = "root";
                  nix.nixPath = [ "nixpkgs=${nixpkgs}" ];
                  system.stateVersion = config.system.nixos.release;
                  documentation.enable = false;
                  # Power off VM when the user exits the shell
                  systemd.services."serial-getty@".preStop = ''
                    echo o >/proc/sysrq-trigger
                  '';
                  # Pre-build a minimal container
                  system.extraDependencies =
                    let
                      basicContainer = import ./eval-config.nix {
                        nixosPath = "${nixpkgs}/nixos";
                        inherit system;
                        systemConfig = { };
                      };
                    in
                    [ basicContainer.config.system.build.etc ];
                };
            }).config.system.build.vm;

          runVM = pkgs.writers.writeBash "run-vm" ''
            set -euo pipefail
            tmpDir=$(mktemp -d)
            trap 'rm -rf "$tmpDir"' EXIT
            export NIX_DISK_IMAGE=$tmpDir/vm.img

            export QEMU_OPTS="-smp $(nproc) -m 2000"
            ${packages.vm}/bin/run-*-vm
          '';

          debugTest = pkgs.writers.writeBash "run-debug-test" ''
            set -euo pipefail
            TMPDIR=$(mktemp -d)
            export TMPDIR
            trap 'rm -rf "$TMPDIR"' EXIT

            export QEMU_OPTS="-smp $(nproc) -m 2000"
            ${packages.test.driver}/bin/nixos-test-driver <(
              echo "start_all(); import code; code.interact(local=globals())"
            )
          '';

          updateReadme = pkgs.writers.writeBash "update-readme" ''
            exec ${pkgs.python3}/bin/python3 ./util/readme.py update-usage
          '';

          testReadme = pkgs.writers.writeBash "test-readme" ''
            export PATH=${
              lib.makeBinPath [
                pkgs.python3
                pkgs.curl
              ]
            }:$PATH
            exec bash ./util/test-readme.sh "$@"
          '';
        };

        apps = {
          # Run a NixOS VM where extra-container is installed
          vm = {
            type = "app";
            program = toString packages.runVM;
            meta.description = "Run a NixOS VM with extra-container installed";
          };

          # Run a Python test driver shell inside the test VM
          debugTest = {
            type = "app";
            program = toString packages.debugTest;
            meta.description = "Start a Python test driver shell inside the test VM";
          };

          updateReadme = {
            type = "app";
            program = toString packages.updateReadme;
            meta.description = "Copy the extra-container usage text into README.md";
          };

          testReadme = {
            type = "app";
            program = toString packages.testReadme;
            meta.description = "Run the README example end to end (needs sudo)";
          };
        };

        checks = { inherit (packages) test; };
      }
    ));
}
