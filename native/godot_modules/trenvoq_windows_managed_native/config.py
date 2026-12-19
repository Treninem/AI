def can_build(env, platform):
    # Linux is a disposable same-process link smoke, never a provider rollout.
    return platform in ("windows", "linuxbsd") and env["arch"] == "x86_64"


def configure(env):
    pass
