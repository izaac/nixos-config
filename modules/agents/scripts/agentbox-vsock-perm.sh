for _ in $(seq 1 100); do
  [ -S /var/lib/microvms/agentbox/notify.vsock ] && break
  sleep 0.1
done
chmod 0660 /var/lib/microvms/agentbox/notify.vsock
