#!/bin/bash
K=/tmp/osborn_key
S="ssh -i $K -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=8 -o LogLevel=ERROR root@172.16.42.1"
$S 'ln -sf /usr/local/bin/pd-mapper /usr/bin/pd-mapper; ln -sf /usr/local/bin/qrtr-lookup /usr/bin/qrtr-lookup 2>/dev/null; mkdir -p /var/lib/rmtfs /etc/systemd/system /var/lib/tqftpserv; ln -sf /dev/mmcblk1p33 /var/lib/rmtfs/modemst1; ln -sf /dev/mmcblk1p34 /var/lib/rmtfs/modemst2; ln -sf /dev/mmcblk1p31 /var/lib/rmtfs/fsc; ln -sf /dev/mmcblk1p6 /var/lib/rmtfs/fsg; printf "[Unit]
Description=Qualcomm PD mapper service
After=local-fs.target

[Service]
ExecStart=/usr/bin/pd-mapper
Restart=always
RestartSec=1

[Install]
WantedBy=multi-user.target
" > /etc/systemd/system/pd-mapper.service; printf "[Unit]
Description=QRTR TFTP service
After=pd-mapper.service

[Service]
ExecStart=/usr/bin/tqftpserv
Restart=always
RestartSec=1

[Install]
WantedBy=multi-user.target
" > /etc/systemd/system/tqftpserv.service; printf "[Unit]
Description=Qualcomm remotefs service (read-only shadow)
After=pd-mapper.service

[Service]
ExecStart=/usr/bin/rmtfs -r -P -v -o /var/lib/rmtfs
Restart=always
RestartSec=1

[Install]
WantedBy=multi-user.target
" > /etc/systemd/system/rmtfs.service; systemctl daemon-reload; systemctl enable --now pd-mapper tqftpserv rmtfs 2>&1 | tail -4; sleep 2; systemctl is-active pd-mapper tqftpserv rmtfs; journalctl -u pd-mapper -u tqftpserv -u rmtfs --no-pager -n 20 2>&1 | tail -18'
