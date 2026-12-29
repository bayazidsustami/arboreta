import ast
import math
from dataclasses import dataclass


@dataclass
class TideStatement:
    line_no: int
    indent: int
    code: str


class TideCompiler:
    """Compiles tide-gated indentation blocks into executable Python code."""

    def __init__(self, sea_level_expr: str = "0.0"):
        self.sea_level_expr = sea_level_expr

    @staticmethod
    def lunar_tide(tick: int, phase: float = 0.0) -> float:
        """Simulates semidiurnal + spring/neap tidal height from lunar pull."""
        semidiurnal = math.cos(2.0 * math.pi * tick / 12.0 + phase)
        spring_neap = 0.45 * math.cos(2.0 * math.pi * tick / 28.0 + 0.5 * phase)
        return semidiurnal + spring_neap

    def parse(self, source: str) -> list[TideStatement]:
        """Parses non-empty lines and records indentation depth as tidal elevation."""
        stmts: list[TideStatement] = []
        for idx, raw in enumerate(source.splitlines(), start=1):
            stripped = raw.lstrip(" \t")
            if not stripped or stripped.startswith("#"):
                continue
            leading = raw[: len(raw) - len(stripped)]
            # Treat 4 spaces (or 1 tab) as one unit of elevation height.
            depth = leading.count("\t") + leading.count(" ") / 4.0
            stmts.append(TideStatement(line_no=idx, indent=depth, code=stripped.rstrip()))
        return stmts

    def compile(self, source: str) -> ast.Module:
        """Lowers tide-indented source into a Python AST guarded by lunar gravity."""
        stmts = self.parse(source)
        body: list[ast.stmt] = []

        for s in stmts:
            # A block is exposed (executable) when simulated lunar gravity pulls
            # the tide below the variable-dependent sea level adjusted by elevation.
            guard = (
                f"(_lunar_gravity > 0.0) and "
                f"((_tide_height - {s.indent!r}) < ({self.sea_level_expr}))"
            )
            inner = ast.parse(s.code, mode="exec").body
            if_node = ast.If(
                test=ast.parse(guard, mode="eval").body,
                body=inner,
                orelse=[],
            )
            body.append(if_node)

        module = ast.Module(body=body, type_ignores=[])
        ast.fix_missing_locations(module)
        return module

    def run(self, source: str, ticks: int = 12, phase: float = 0.0, env: dict | None = None) -> dict:
        """Executes the compiled program across discrete tidal ticks."""
        tree = self.compile(source)
        compiled = compile(tree, filename="<tide_program>", mode="exec")
        ns: dict = {
            "sea_level": 0.25,
            "math": math,
            "__builtins__": __builtins__,
        }
        if env:
            ns.update(env)

        for tick in range(ticks):
            tide = self.lunar_tide(tick, phase)
            # Simulated lunar pull strength (positive when moon is overhead/nadir).
            lunar_gravity = max(0.0, math.cos(math.pi * tick / 6.0 + phase))
            ns["_tick"] = tick
            ns["_tide_height"] = tide
            ns["_lunar_gravity"] = lunar_gravity
            exec(compiled, ns)
        return ns


if __name__ == "__main__":
    program = """
sea_level = 0.15 + 0.2 * math.sin(_tick * 0.5)
    print(f"[tick={_tick:02d} tide={_tide_height:+.2f} sea={sea_level:+.2f}] shoal_event")
        print(f"  [tick={_tick:02d} tide={_tide_height:+.2f} sea={sea_level:+.2f}] deep_basin_event")
"""
    compiler = TideCompiler(sea_level_expr="sea_level")
    compiler.run(program, ticks=12, phase=0.2)