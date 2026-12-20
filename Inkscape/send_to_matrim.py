#!/usr/bin/env python3
import pathlib
import subprocess
import tempfile
import inkex


class SendToMatrim(inkex.EffectExtension):
    def effect(self):
        app = pathlib.Path.home() / "Applications/Matrim Studio.app"
        if not app.exists():
            app = pathlib.Path("/Applications/Matrim Studio.app")
        if not app.exists():
            raise inkex.AbortExtension("Install Matrim Studio in Applications first.")
        directory = pathlib.Path(tempfile.mkdtemp(prefix="matrim-inkscape-"))
        copy = directory / "Inkscape Artwork.svg"
        self.document.write(str(copy), encoding="utf-8", xml_declaration=True)
        try:
            subprocess.run(
                ["/usr/bin/open", "-a", str(app), str(copy)],
                check=True,
                capture_output=True,
            )
        except (OSError, subprocess.CalledProcessError) as error:
            raise inkex.AbortExtension(
                "Could not open Matrim Studio: " + str(error)
            ) from error


if __name__ == "__main__":
    SendToMatrim().run()
