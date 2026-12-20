# Android Hybrid Multi-System IoT Scaffold

This repository includes a Bash workflow for an Ionic/Angular Android app and a generic Linux IoT service.

## 1. Configure

```bash
cp .env.iot.example .env.iot
```

Set at least:

- `IOT_HOST`: IoT device hostname or IP address
- `IOT_USER`: SSH account
- `IOT_PORT`: SSH port, usually `22`
- `IOT_REMOTE_PATH`: deployment path on the device
- `IOT_SSH_KEY`: optional private-key path

## 2. Use the scaffold

```bash
chmod +x scripts/android-iot.sh
./scripts/android-iot.sh check
./scripts/android-iot.sh setup
./scripts/android-iot.sh install
./scripts/android-iot.sh test
./scripts/android-iot.sh build
./scripts/android-iot.sh start
```

## 3. Deploy to the Linux IoT device

SCP/rsync deployment keeps a previous copy and can restore PM2-managed service state:

```bash
./scripts/android-iot.sh deploy-scp
```

Docker deployment builds locally, transfers the image, and starts it with an automatic restart policy:

```bash
./scripts/android-iot.sh deploy-docker
```

To pull source changes and redeploy Docker:

```bash
./scripts/android-iot.sh update
```
