FROM public.ecr.aws/lambda/python:3.12

RUN pip install --no-cache-dir dbt-core==1.12.8 dbt-athena-community==1.11.3

COPY coinflow_cloud_dbt/ ${LAMBDA_TASK_ROOT}/coinflow_cloud_dbt/
COPY coinflow_cloud_dbt/dbt_runner.py ${LAMBDA_TASK_ROOT}/dbt_runner.py

CMD ["dbt_runner.lambda_handler"]
