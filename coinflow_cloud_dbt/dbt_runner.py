import logging
import multiprocessing
import multiprocessing.context
import os
import shutil
import threading

# AWS Lambda has no /dev/shm; replace POSIX multiprocessing locks with threading locks
multiprocessing.RLock = threading.RLock
multiprocessing.Lock = threading.Lock
multiprocessing.context.BaseContext.RLock = lambda self: threading.RLock()
multiprocessing.context.BaseContext.Lock = lambda self: threading.Lock()

from dbt.cli.main import dbtRunner  # noqa: E402

logger = logging.getLogger()
logger.setLevel(logging.INFO)

PROJECT_DIR = "/var/task/coinflow_cloud_dbt"
WRITABLE_DIR = "/tmp/coinflow_cloud_dbt"


def _prepare_writable_project() -> str:
    """Copy dbt project to /tmp and remove Windows target/logs artifacts."""
    if os.path.exists(WRITABLE_DIR):
        shutil.rmtree(WRITABLE_DIR)
    shutil.copytree(
        PROJECT_DIR,
        WRITABLE_DIR,
        ignore=shutil.ignore_patterns("target", "logs", "*.msgpack"),
    )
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
            "--threads",
            "1",
            "--single-threaded",
        ]
        res = dbt.invoke(cli_args)

        if not res.success:
            error_msg = f"dbt {cmd} failed! Halting pipeline."
            logger.error(error_msg)
            raise RuntimeError(error_msg)

    logger.info("All dbt commands succeeded: %s", commands)
    return {"status": "success", "commands": commands}
