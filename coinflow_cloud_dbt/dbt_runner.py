import logging
import os
import shutil
from dbt.cli.main import dbtRunner

logger = logging.getLogger()
logger.setLevel(logging.INFO)

PROJECT_DIR = "/var/task/coinflow_cloud_dbt"
WRITABLE_DIR = "/tmp/coinflow_cloud_dbt"


def _prepare_writable_project() -> str:
    """Copy dbt project to /tmp so dbt can write target/ and logs/ inside Lambda."""
    if os.path.exists(WRITABLE_DIR):
        shutil.rmtree(WRITABLE_DIR)
    shutil.copytree(PROJECT_DIR, WRITABLE_DIR)
    return WRITABLE_DIR


def lambda_handler(event, context):
    work_dir = _prepare_writable_project()
    dbt = dbtRunner()

    commands = (
        event.get("commands", ["run", "test"])
        if isinstance(event, dict)
        else ["run", "test"]
    )

    for cmd in commands:
        logger.info("Executing dbt %s...", cmd)
        cli_args = [
            cmd,
            "--project-dir",
            work_dir,
            "--profiles-dir",
            work_dir,
            "--target",
            "dev",
        ]
        res = dbt.invoke(cli_args)

        if not res.success:
            error_msg = f"dbt {cmd} failed! Halting pipeline."
            logger.error(error_msg)
            raise RuntimeError(error_msg)

    logger.info("All dbt commands succeeded: %s", commands)
    return {"status": "success", "commands": commands}
