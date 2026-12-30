# Third-party notices

BscPyLGTV is based on and depends on the projects below. None of their packages
are included in this repository or in the built app. On first launch the app can
download them from PyPI into its own Python environment, where each package
carries its full license text.

| Project | Use | License |
| --- | --- | --- |
| [bscpylgtv](https://github.com/chros73/bscpylgtv) by chros73 | TV control and calibration; the basis of this project | MIT |
| [aiopylgtv](https://github.com/bendavid/aiopylgtv) by Josh Bendavid | Project that bscpylgtv is derived from | MIT, per the notice below |
| [NumPy](https://numpy.org) | LUT and calibration data | BSD-3-Clause AND 0BSD AND MIT AND Zlib AND CC0-1.0 |
| [websockets](https://github.com/python-websockets/websockets) | Connection to the TV | BSD-3-Clause |
| [sqlitedict](https://github.com/piskvorky/sqlitedict) | Pairing key storage | Apache-2.0 |

## bscpylgtv license

```text
The MIT License (MIT)

Copyright (c) 2017 Dennis Karpienski
Copyright (c) 2019 Josh Bendavid

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
