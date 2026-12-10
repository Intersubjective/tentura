"""Check the gate plan the configured Alloy recipe actually consumes."""

import asyncio
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import shlex
import subprocess
import tempfile
from types import SimpleNamespace
import unittest

from alloy.config import load_recipe
from alloy.recipes.gate_order import load_ranking, order_checks
from alloy.recipes.landing_gate import _make_node_landing_gate, gate_checks


ROOT = Path(__file__).resolve().parent.parent
CHANGED = ("packages/server/lib/env.dart", "packages/client/pubspec.yaml")
SHARED_PROFILES = {"server-mr", "pg-serial"}
CLIENT_PROFILES = {"client-all", "client-affected"}
SERVER_UNIT = "server-unit"


def concurrent_profiles(ranking):
    """Read both a stage's separate commands and a combined runner command."""
    for stage in ranking.get("stages", []):
        if not (stage.get("parallel") or stage.get("concurrent")
                or stage.get("mode") in {"parallel", "concurrent"}):
            continue
        commands = stage.get("commands", [])
        if isinstance(stage.get("parallel"), list):
            commands = stage["parallel"]
        yield {
            argument
            for entry in commands
            for argument in shlex.split(entry["cmd"] if isinstance(entry, dict) else entry)
        }


class LandingGateRankingTest(unittest.TestCase):
    def setUp(self):
        self.recipe = load_recipe("tdd-loop-medium-no-context", project=ROOT)
        self.ranking, self.reason = load_ranking(self.recipe.landing_gate_order, [ROOT])
        selected = gate_checks(self.recipe.landing_gate, CHANGED)
        self.plan = order_checks(selected, CHANGED, self.ranking, self.reason)

    def test_recipe_uses_current_ranking_and_rejects_it_after_max_age(self):
        spec = self.recipe.landing_gate_order
        self.assertIsNotNone(spec)
        # Exercise Alloy's real reader with the recipe's age limit even on
        # a checkout where the project has not published the ranking yet.
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            path = root / spec.ranking
            path.parent.mkdir(parents=True)
            generated = datetime.now(timezone.utc)
            path.write_text(json.dumps({"version": 1, "generated_at": generated.isoformat()}))
            expires = generated + timedelta(days=spec.max_age_days)
            fresh, reason = load_ranking(spec, [root], now=expires)
            self.assertIsNotNone(fresh, reason)
            expired, reason = load_ranking(spec, [root], now=expires + timedelta(hours=1))
            self.assertIsNone(expired)
            self.assertIn("stale", reason)

        self.assertIsNone(self.plan.fallback, self.plan.report())
        self.assertTrue(self.plan.checks)

    def assert_shared_and_client_stage(self, ranking, *, include_server_unit=False):
        concurrent = list(concurrent_profiles(ranking))
        # A standalone serial server-unit gate can remain selected while its
        # interference audit is pending. A concurrent unit entry must share
        # the same stage as both established lane participants.
        unit_required = include_server_unit or any(SERVER_UNIT in stage for stage in concurrent)
        required = "Postgres, client and server-unit" if unit_required else "Postgres and client"
        self.assertTrue(any(
            SHARED_PROFILES & stage and CLIENT_PROFILES & stage
            and (not unit_required or SERVER_UNIT in stage)
            for stage in concurrent
        ), f"The ranking needs one concurrent stage for {required}. Stages: {ranking.get('stages')}")

    def test_published_ranking_groups_postgres_and_client_in_one_concurrent_stage(self):
        self.assertIsNotNone(self.ranking, self.reason)
        self.assert_shared_and_client_stage(self.ranking)

    def generated_ranking(self, *options):
        script = ROOT / "scripts/landing_gate_lane_ranking.py"
        self.assertTrue(script.is_file(), "The project has no landing gate ranking generator.")
        result = subprocess.run(
            ["python3", str(script), "--dry-run", *options], cwd=ROOT, timeout=15,
            text=True, capture_output=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def test_ranking_generator_emits_the_concurrent_stage(self):
        self.assert_shared_and_client_stage(self.generated_ranking())

    def test_ranking_generator_places_approved_server_unit_in_the_same_stage(self):
        self.assert_shared_and_client_stage(
            self.generated_ranking("--include-server-unit"), include_server_unit=True,
        )

    def test_selected_gate_checks_start_postgres_and_client_together(self):
        unit_selected = self.ranking is not None and any(
            SERVER_UNIT in stage for stage in concurrent_profiles(self.ranking)
        )

        async def run_gate():
            peer_ready = asyncio.Event()
            started = set()
            active = set()
            started_unit = False
            overlapped = False

            async def run_check(request, **_):
                nonlocal overlapped, started_unit
                args = set(shlex.split(request.command))
                lanes = set()
                if args & SHARED_PROFILES:
                    lanes.add("shared-instance")
                if args & CLIENT_PROFILES:
                    lanes.add("client")
                started_unit |= SERVER_UNIT in args
                started.update(lanes)
                active.update(lanes)
                if len(active) == 2:
                    overlapped = True
                    peer_ready.set()
                if lanes:
                    try:
                        await asyncio.wait_for(peer_ready.wait(), timeout=0.25)
                    except TimeoutError:
                        pass
                    finally:
                        active.difference_update(lanes)
                return SimpleNamespace(
                    ok=True,
                    model_dump=lambda **_: {"command": request.command},
                )

            context = SimpleNamespace(
                recipe=self.recipe,
                bead=SimpleNamespace(id="landing-gate-fixture"),
                worktree=SimpleNamespace(path=ROOT),
                worktrees=SimpleNamespace(repo=ROOT, changed_files=lambda *a, **k: CHANGED),
                set_stage=lambda *args, **kwargs: None,
                run_check=run_check,
            )
            result = await asyncio.wait_for(_make_node_landing_gate(context)({}), timeout=5)
            self.assertEqual(result["landing_gate_route"], "finish")
            self.assertEqual(started, {"shared-instance", "client"}, result["checks"])
            self.assertTrue(overlapped, result["checks"])
            if unit_selected:
                self.assertTrue(started_unit, result["checks"])

        asyncio.run(run_gate())


if __name__ == "__main__":
    unittest.main()
