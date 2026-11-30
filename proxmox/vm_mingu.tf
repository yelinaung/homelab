module "mingu" {
  source = "./modules/vm_clone_module"

  name             = "mingu"
  node_name        = "homelab3"
  vm_id            = 136
  template_vm_id   = 9003
  cpu_cores        = 2
  memory_dedicated = 4096
  disk_size        = 32
  tags             = ["26.04", "linux", "ubuntu", "terraform"]

  cloud_init_user_data = templatefile("${path.module}/templates/cloud-init-base.yml.tftpl", {
    hostname       = "mingu"
    ssh_public_key = trimspace(file("${path.module}/data/ubuntu.pub"))
  })
}
