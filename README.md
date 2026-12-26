# analysis-vm-autounattend

Builds an ISO that installs Windows 10 and FLARE-VM fully unattended in a VM you create.

```
create_iso.py                        creates the ISO from a TOML and a FLARE-VM config

requirements.txt                     Python dependencies (pycdlib)
LICENSE                              Apache License 2.0

configs/unattend.toml                Windows settings: account, firmware, product key, languages, ...
configs/flare-config-workshop.xml    FLARE-VM config: workshop selection (packages, tweaks, extra languages)
configs/flare-config-full.xml        FLARE-VM config: FLARE-VM's default (all packages)

templates/autounattend.xml.template  Windows Setup answer file (BIOS and UEFI disk layout; `firmware` picks one)
templates/common.ps1.template        settings + helpers (scripts/common.ps1 on the ISO)

scripts/1_specialize.ps1             specialize pass: copy scripts to C:\Unattend, first Defender pass
scripts/2_setup.ps1                  first logon: tweaks, Safe Mode boot
scripts/3_safemode.ps1               Safe Mode: disable Defender services
scripts/4_update.ps1                 Windows Update loop
scripts/5_finalize.ps1               disable Windows Update, verify Defender
scripts/6_flare.ps1                  unattended FLARE-VM install
scripts/7_flare-done.ps1             message box when FLARE-VM has finished
scripts/disable-defender.ps1         helper: Defender/SmartScreen off (used by 1, 2, 3, 5)
```

## Stages

1. **windowsPE**: wipe disk 0, install `edition` from the TOML.
2. **specialize** (`1_specialize`): first Defender pass (Tamper Protection may block it).
3. **OOBE**: skipped; local admin with autologon.
4. **First logon** (`2_setup`): tweaks, reboot into Safe Mode.
5. **Safe Mode** (`3_safemode`): disable the Defender services, reboot.
6. **Updates** (`4_update`): install and reboot until none are left (max 15 passes). Skips Windows 11, Defender and MSRT updates.
7. **Finalize** (`5_finalize`): disable Windows Update, verify Defender. If it is still active, automated setup stops; proceed manually steps.
8. **FLARE-VM** (`6_flare`): `install.ps1 -password <pw> -noWait -noGui -noChecks -customConfig flare-config.xml`
   (`-noPassword` instead if the password is empty), only if Defender is off.
9. **Done** (`7_flare-done`): message box listing failed packages (warning after 12 h).

Logs: `C:\Unattend\logs`, FLARE-VM: `log.txt` in `VM_COMMON_DIR` (default `C:\ProgramData\_VM`).

## Usage

1. Edit `configs/unattend.toml` (all entries are required) and pick or edit a FLARE-VM config in `configs/`. Package ids: https://github.com/mandiant/VM-Packages
2. Create the ISO (Python ≥ 3.11):
   ```
   python -m venv venv
   source venv/bin/activate        # Windows: venv\Scripts\activate.bat or venv\Scripts\Activate.ps1
   pip install -r requirements.txt
   python create_iso.py configs/unattend.toml configs/flare-config-workshop.xml unattend.iso
   ```
   All three arguments are required. The ISO is staged in `./tmp`, which is removed afterwards.
3. Download the [Win10 ISO](https://www.microsoft.com/en-us/software-download/windows10ISO): edition
   "Windows 10 (multi-edition ISO)", product language "English (United States)", 64-bit. This matches
   `edition` and `ui_language` in the provided `configs/unattend.toml`; for another language, change `ui_language`.
4. Create the VM (VirtualBox):
   - New VM: select the Win10 ISO, OS "Microsoft Windows", OS version "Windows 10 (64-bit)",
     and **uncheck "Proceed with Unattended Installation"**.
   - ≥ 4 GB RAM, ≥ 80 GB disk. Leave "Enable EFI" off to match `firmware = "bios"` in the TOML.
   - After creating it, open the VM's settings, add a second optical drive under *Storage*, mount `unattend.iso`
     in it, and save. The network stays NAT (needed for the updates and FLARE-VM).

   VMware Workstation creates UEFI VMs by default: set `firmware = "efi"` in the TOML there.
5. Start the VM and wait several hours until the "FLARE-VM installation is complete" message box appears.
6. Optional: install more languages and keyboard layouts in *Settings > Time & Language > Language*
   (needs internet, so before step 7). To have them from the start instead, set `input_locale` etc. in the TOML
   or add `<locales>` to the FLARE-VM config before building.
7. Switch the network to Host-only / Internal.
   Install Guest Additions / VMware Tools afterwards if you want them (not before exporting an OVA).

## Caveats

- The Win10 ISO must match two TOML entries:
  - `edition`: which edition of the multi-edition ISO (Home, Education, Pro, ...) to install, e.g. `"Windows 10 Pro"`.
    The exact names: `dism /Get-WimInfo /WimFile:D:\sources\install.esd` (Windows) or `wiminfo` (Linux, wimlib).
    Use Pro (or Education/Enterprise), not Home: Home ignores some of the policies the scripts set
    (e.g. the Windows Update policies), so Windows Update and parts of the Defender setup may not be disabled reliably.
    Changing `edition` also needs a matching `product_key`.
  - `ui_language`: the language you picked for the download, e.g. `"en-US"` for "English (United States)"
    (`"en-GB"` for "English International", `"de-DE"` for "German").
- Win10 22H2 is out of support since 2025-10-14; updates stop there.
- Defender still active: turn off Tamper Protection, run `C:\Unattend\disable-defender.ps1` elevated, reboot,
  then run `C:\Unattend\6_flare.ps1` elevated (also listed in `FLARE-NEXT-STEPS.txt` on the desktop).
- Guest Additions / VMware Tools can be fingerprinted by malware.

## Legal

- Unofficial project, not affiliated with or endorsed by Mandiant or Google. FLARE-VM: https://github.com/mandiant/flare-vm
- This project is licensed under the Apache License 2.0 (`LICENSE`). The files in `configs/*.xml` are derived from
  FLARE-VM's `config.xml` (Copyright 2017 Google LLC, Apache License 2.0).
- FLARE-VM's installer and the tools it installs are downloaded during the installation, not distributed here.
  As FLARE-VM's legal notice states, you must review, accept and comply with the license terms of each installed package.
- You need a valid Windows license. The generic product key only selects the edition; it does not activate Windows.
