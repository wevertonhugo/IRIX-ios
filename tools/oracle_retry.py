"""Tenta criar o servidor do IRIX na Oracle (Apply da stack) até conseguir vaga."""
import os, sys, time
import oci
from oci.resource_manager.models import CreateJobDetails, CreateApplyJobOperationDetails

out = open(os.environ.get("GITHUB_OUTPUT", os.devnull), "a")
config = oci.config.from_file(os.path.expanduser("~/.oci/config"))
rm = oci.resource_manager.ResourceManagerClient(config)
cc = oci.core.ComputeClient(config)
vn = oci.core.VirtualNetworkClient(config)
stack_id = os.environ["STACK_ID"].strip()
comp = rm.get_stack(stack_id).data.compartment_id


def server():
    for i in cc.list_instances(comp, display_name="irix").data:
        if i.lifecycle_state not in ("TERMINATED", "TERMINATING"):
            return i
    return None


def finish(inst):
    ip = ""
    for att in cc.list_vnic_attachments(comp, instance_id=inst.id).data:
        ip = vn.get_vnic(att.vnic_id).data.public_ip or ip
    url = f"https://{ip.replace('.', '-')}.sslip.io" if ip else ""
    print(f"SERVIDOR CRIADO: {inst.lifecycle_state} IP={ip} {url}")
    out.write(f"done=true\nip={ip}\nurl={url}\n")
    sys.exit(0)


inst = server()
if inst:
    finish(inst)

for j in rm.list_jobs(stack_id=stack_id, sort_by="TIMECREATED", sort_order="DESC", limit=5).data:
    if j.lifecycle_state in ("ACCEPTED", "IN_PROGRESS"):
        print("Já existe um Apply em andamento; tento na próxima rodada.")
        sys.exit(0)

job = rm.create_job(CreateJobDetails(
    stack_id=stack_id,
    job_operation_details=CreateApplyJobOperationDetails(execution_plan_strategy="AUTO_APPROVED"))).data
print("Apply iniciado:", job.id)
state = job.lifecycle_state
for _ in range(60):
    time.sleep(10)
    state = rm.get_job(job.id).data.lifecycle_state
    if state in ("SUCCEEDED", "FAILED", "CANCELED"):
        break
print("Resultado:", state)
if state == "SUCCEEDED":
    for _ in range(12):
        inst = server()
        if inst:
            finish(inst)
        time.sleep(10)
try:
    logs = rm.get_job_logs(job.id, level_greater_than_or_equal_to="ERROR").data
    for l in logs[-5:]:
        print("  ", l.message)
except Exception as e:
    print("(sem log)", e)
print("Ainda sem vaga. Nova tentativa na próxima rodada.")
