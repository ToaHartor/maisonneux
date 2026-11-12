#!/bin/bash

set -euo pipefail

# This script is used to restore a backup on an existing cluster

VELERO_NAMESPACE="system-backup"

DEPLOYMENTS=(
  # When an annotation is added to a pvc that should be backed up, add an entry to the following array
  # Format : "deployment, namespace, pvc1|pvc2, appname"
  "deployment/suwayomi, media, suwayomi, suwayomi"
  "deployment/kavita, media, kavita, kavita"
  "deployment/opencloud, services, opencloud, opencloud"
  "deployment/qbittorrent, media, qbittorrent, qbittorrent"
  "deployment/jellyfin, media, jellyfin-config|jellyfin-data, jellyfin"
  "deployment/forgejo, services, forgejo-git, forgejo"
  "deployment/hermes, ai, hermes-data, hermes"
  "deployment/karakeep, services, karakeep, karakeep"
  "deployment/papra, services, papra, papra"
  "deployment/obsidian-couchdb, services, obsidian-couchdb, obsidian-livesync"
  # kanidm (auth-system): state lives on the kaniop-managed StatefulSet
  # kanidm-default, PVC kanidm-data-0 (volumeClaimTemplate name kanidm-data,
  # created as <template-name>-<ordinal>). kaniop re-scales the STS on its
  # own reconcile, and the STS controller recreates the PVC right after
  # pre_restore_deploy's delete+scale-up - the default (restore_all) path
  # relies on --existing-resource-policy update to replace the recreated PVC
  # with the snapshot data. If the staged path errors with "pvc already
  # exists", re-run: kubectl delete pvc/kanidm-data-0 -n auth-system
  "statefulset/kanidm-default, auth-system, kanidm-data-0, kanidm"
  # "statefulset/garage-gateway-gateway, operators, metadata-garage-gateway-gateway-0, garage" # TODO
  # "jellyseerr, media, jellyseerr-config, jellyseerr"
)

if [ -z "$1" ]; then
  echo "No backup schedule or backup name is given. Parameter should be either 'schedule' for the latest schedule, or <backup-name> for a specific one. Add --staged to separate secret restore from pvc."
  exit 1
fi

BACKUP_ARG="--from-schedule velero-global"
if [[ $1 != "schedule" ]]; then
  if ! velero get backup "$1" -n "$VELERO_NAMESPACE"; then
    echo "Backup $1 could not be found"
  fi
  echo "Using backup $1"
  BACKUP_ARG="--from-backup $1"
else
  echo "Using latest scheduled backup"
fi


function restore_deploy_pvc() {
  deploy="$1"
  namespace="$2"
  pvc="$3"
  appname="$4"

  pre_restore_deploy "$deploy" "$namespace" "$pvc"
  # shellcheck disable=SC2086
  velero restore create  -n "$VELERO_NAMESPACE" --restore-volumes -l "app.kubernetes.io/name=${appname}" --exclude-resources externalsecrets,secrets,pv $BACKUP_ARG -w
  post_restore_deploy "$deploy" "$namespace" "$pvc"
}


function pre_restore_deploy() {
  deploy="$1"
  namespace="$2"
  pvc="$3"
  # Scale down deployment to zero
  kubectl scale --replicas=0 "$deploy" -n "$namespace"

  IFS='|' read -r -a pvcarray <<< "$pvc"

  # Remove PVC(s)
  for element in "${pvcarray[@]}"
  do
    kubectl delete "pvc/$element" -n "$namespace" --ignore-not-found
  done

  # Scale up again directly after, it will wait for the pvc to be released by the restore job and available
  kubectl scale --replicas=1 "$deploy" -n "$namespace"

}

function post_restore_deploy() {
  deploy="$1"
  namespace="$2"
  pvc="$3"

  IFS='|' read -r -a pvcarray <<< "$pvc"

  # Wait for PVC to be bound
  for element in "${pvcarray[@]}"
  do
    kubectl wait --for=jsonpath='{.status.phase}'=Bound "pvc/$element" -n "$namespace" --timeout 5m
  done
}


function restore_all() {
  # Delete all pvcs at once

  for deployment in "${DEPLOYMENTS[@]}"
  do
    IFS=', ' read -r -a deployArgs <<< "$deployment"

    pre_restore_deploy "${deployArgs[@]}"

  done

  # Restore everything
  # shellcheck disable=SC2086
  velero restore create  -n "$VELERO_NAMESPACE" --restore-volumes --include-cluster-resources --exclude-resources pv $BACKUP_ARG --existing-resource-policy update -w

  # Wait for pvc to be bound
  for deployment in "${DEPLOYMENTS[@]}"
  do
    IFS=', ' read -r -a deployArgs <<< "$deployment"

    post_restore_deploy "${deployArgs[@]}"

  done

}

function restore_staged() {
  # Restore externalsecrets and secrets

  # shellcheck disable=SC2162
  read -p "Restore secrets ? ([y]es/[n]o) : " restore_input

  if [ "$restore_input" == "y" ]; then
    # shellcheck disable=SC2086
    velero restore create -n "$VELERO_NAMESPACE" --include-cluster-resources --exclude-resources pv,pvc $BACKUP_ARG --existing-resource-policy update -w
  fi

  # Restore individual pvc loop
  for deployment in "${DEPLOYMENTS[@]}"
  do
    IFS=', ' read -r -a deployArgs <<< "$deployment"
    # shellcheck disable=SC2162
    read -p "Restore pvc ${deployArgs[1]}/${deployArgs[2]} ? ([y]es/[n]o) : " restore_input

    if [ "$restore_input" == "y" ]; then
      restore_deploy_pvc "${deployArgs[@]}"
      sleep 1 # in order to not have colliding restores if it already exists
    fi
  done
}

echo "Set backup resource location to ReadOnly"
kubectl patch backupstoragelocation default \
    --namespace "$VELERO_NAMESPACE" \
    --type merge \
    --patch '{"spec":{"accessMode":"ReadOnly"}}'


# shellcheck disable=SC2162
read -p "Ask for confirmation for each restore ? ([y]es/[n]o) : " confirm_input
if [ "$confirm_input" == "y" ]; then
  restore_staged
else
  restore_all
fi

echo "Set backup resource location back to ReadWrite"
kubectl patch backupstoragelocation default \
    --namespace "$VELERO_NAMESPACE" \
    --type merge \
    --patch '{"spec":{"accessMode":"ReadWrite"}}'

echo "Do not forget to clean the remaining PersistentVolumes :"
kubectl get pv | grep Released
