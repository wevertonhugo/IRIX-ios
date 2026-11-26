# IRIX STUDIO AI - servidor gratuito na Oracle Cloud (Resource Manager)
terraform {
  required_version = ">= 1.2"
  required_providers {
    oci = { source = "oracle/oci" }
    tls = { source = "hashicorp/tls" }
  }
}

variable "tenancy_ocid" {}
variable "compartment_ocid" {}
variable "region" {}
variable "senha" {
  type      = string
  sensitive = true
  validation {
    condition     = can(regex("^[A-Za-z0-9@#!._-]{10,}$", var.senha))
    error_message = "A senha precisa ter pelo menos 10 caracteres: letras, números ou @ # ! . _ -"
  }
}
variable "ocpus" {
  type    = number
  default = 1
}
variable "memoria_gb" {
  type    = number
  default = 6
}

provider "oci" {
  region = var.region
}

data "oci_identity_availability_domains" "ads" {
  compartment_id = var.tenancy_ocid
}

data "oci_core_images" "ubuntu" {
  compartment_id           = var.compartment_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04"
  shape                    = "VM.Standard.A1.Flex"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
  filter {
    name   = "display_name"
    values = ["^Canonical-Ubuntu-24\\.04-aarch64-.*"]
    regex  = true
  }
}

resource "oci_core_vcn" "irix" {
  compartment_id = var.compartment_ocid
  display_name   = "irix-rede"
  cidr_blocks    = ["10.10.0.0/16"]
  dns_label      = "irix"
}

resource "oci_core_internet_gateway" "irix" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.irix.id
  display_name   = "irix-internet"
  enabled        = true
}

resource "oci_core_route_table" "irix" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.irix.id
  display_name   = "irix-rotas"
  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.irix.id
  }
}

resource "oci_core_security_list" "irix" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.irix.id
  display_name   = "irix-portas"
  egress_security_rules {
    destination = "0.0.0.0/0"
    protocol    = "all"
  }
  dynamic "ingress_security_rules" {
    for_each = [22, 80, 443]
    content {
      source   = "0.0.0.0/0"
      protocol = "6"
      tcp_options {
        min = ingress_security_rules.value
        max = ingress_security_rules.value
      }
    }
  }
}

resource "oci_core_subnet" "irix" {
  compartment_id             = var.compartment_ocid
  vcn_id                     = oci_core_vcn.irix.id
  display_name               = "irix-publica"
  cidr_block                 = "10.10.1.0/24"
  dns_label                  = "publica"
  route_table_id             = oci_core_route_table.irix.id
  security_list_ids          = [oci_core_security_list.irix.id]
  prohibit_public_ip_on_vnic = false
}

resource "tls_private_key" "ssh" {
  algorithm = "ED25519"
}

resource "oci_core_instance" "irix" {
  compartment_id      = var.compartment_ocid
  availability_domain = data.oci_identity_availability_domains.ads.availability_domains[0].name
  display_name        = "irix"
  shape               = "VM.Standard.A1.Flex"
  shape_config {
    ocpus         = var.ocpus
    memory_in_gbs = var.memoria_gb
  }
  source_details {
    source_type             = "image"
    source_id               = data.oci_core_images.ubuntu.images[0].id
    boot_volume_size_in_gbs = 50
  }
  create_vnic_details {
    subnet_id        = oci_core_subnet.irix.id
    assign_public_ip = true
  }
  metadata = {
    ssh_authorized_keys = tls_private_key.ssh.public_key_openssh
    user_data           = base64encode(replace(file("${path.module}/cloud-init.sh"), "TroqueEstaSenha123", var.senha))
  }
}

output "endereco_do_irix" {
  value = "https://${replace(oci_core_instance.irix.public_ip, ".", "-")}.sslip.io"
}
output "ip_publico" {
  value = oci_core_instance.irix.public_ip
}
output "chave_ssh_privada" {
  value     = tls_private_key.ssh.private_key_openssh
  sensitive = true
}
