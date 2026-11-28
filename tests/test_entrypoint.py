# Copyright 2026 Michael Konrad 
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#       http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

"""Unit tests for the testable helper functions in entrypoint.sh.

entrypoint.sh is a Python script (with a ``#!/usr/bin/env python`` shebang) that
also contains ``if __name__ == "__main__": main()``. To import it as a module
without running ``main()`` (which would try to start Tomcat), we copy it to a
temporary ``.py`` file and load that. The module's ``__name__`` is therefore the
import name, not ``"__main__"``, so the guard is skipped.
"""

import os
import shutil
import stat
import tempfile
from importlib.util import spec_from_file_location, module_from_spec

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENTRYPOINT_SRC = os.path.join(REPO_ROOT, "entrypoint.sh")

_ENTRYPOINT_MODULE = None


def _load_entrypoint():
    """Load entrypoint.sh as a module (cached), without running main()."""
    global _ENTRYPOINT_MODULE
    if _ENTRYPOINT_MODULE is not None:
        return _ENTRYPOINT_MODULE

    tmp = tempfile.NamedTemporaryFile(suffix=".py", delete=False, mode="w")
    try:
        with open(ENTRYPOINT_SRC, "r", encoding="utf-8") as f:
            tmp.write(f.read())
        tmp.close()
    except Exception:
        if tmp.name and os.path.exists(tmp.name):
            os.unlink(tmp.name)
        raise

    spec = spec_from_file_location("entrypoint_under_test", tmp.name)
    mod = module_from_spec(spec)
    spec.loader.exec_module(mod)
    os.unlink(tmp.name)

    _ENTRYPOINT_MODULE = mod
    return mod


def test_default_allow_is_loopback_only():
    """With REMOTE_ADDR_ALLOW unset, the allow list is loopback + 192.168 only."""
    os.environ.pop("TC_REMOTE_ADDR_ALLOW", None)
    allow = _load_entrypoint().build_remote_addr_allow()
    assert allow == "127.0.0.0/8,::1/128"


def test_opt_in_single_cidr():
    """A single CIDR is used verbatim."""
    os.environ["TC_REMOTE_ADDR_ALLOW"] = "10.42.0.0/16"
    assert _load_entrypoint().build_remote_addr_allow() == "127.0.0.0/8,::1/128,10.42.0.0/16"


def test_opt_in_multi_cidr_strips_quotes_and_whitespace():
    """Comma-separated entries have surrounding quotes/whitespace stripped and are joined with `,`."""
    os.environ["TC_REMOTE_ADDR_ALLOW"] = '10.42.0.0/16, "198.51.100.0/24"'
    assert _load_entrypoint().build_remote_addr_allow() == "127.0.0.0/8,::1/128,10.42.0.0/16,198.51.100.0/24"


def test_build_manager_xml_substitutes_allow_list():
    """The manager.xml template has the allow list substituted in."""
    os.environ["TC_REMOTE_ADDR_ALLOW"] = "10.42.0.0/16"
    xml = _load_entrypoint().build_manager_xml(
        _load_entrypoint().build_remote_addr_allow()
    )
    assert 'allow="127.0.0.0/8,::1/128,10.42.0.0/16"' in xml
    assert "REMOTE_ADDR_ALLOW_PLACEHOLDER" not in xml
    assert 'className="org.apache.catalina.valves.RemoteCIDRValve"' in xml


def test_write_secret_is_0600():
    """Secret files are created with 0o600 (owner read/write only)."""
    os.environ.pop("TC_REMOTE_ADDR_ALLOW", None)
    d = tempfile.mkdtemp()
    try:
        path = os.path.join(d, "secret.conf")
        _load_entrypoint().write_secret(path, "data")
        mode = stat.S_IMODE(os.stat(path).st_mode)
        assert mode == 0o600, oct(mode)
        with open(path, "r", encoding="utf-8") as f:
            assert f.read() == "data"
    finally:
        shutil.rmtree(d)


def test_default_allow_never_allows_all():
    """The default allow list must never be the insecure 0.0.0.0/0."""
    os.environ.pop("TC_REMOTE_ADDR_ALLOW", None)
    assert "0.0.0.0/0" not in _load_entrypoint().build_remote_addr_allow()
