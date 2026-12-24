import unittest
from scripts.render import resources

class RenderTest(unittest.TestCase):
    def test_environments_are_scoped(self):
        repo = "https://example.invalid/demo.git"
        objects = resources(repo, "main")["items"]
        project, dev, prod = objects
        self.assertEqual(project["spec"]["sourceRepos"], [repo])
        self.assertEqual(project["spec"]["clusterResourceWhitelist"], [])
        for app, env in [(dev, "dev"), (prod, "prod")]:
            self.assertEqual(app["spec"]["project"], "demo")
            self.assertEqual(app["spec"]["source"]["path"], f"manifests/overlays/{env}")
            self.assertEqual(app["spec"]["destination"]["namespace"], f"demo-{env}")
            self.assertTrue(app["spec"]["syncPolicy"]["automated"]["selfHeal"])
