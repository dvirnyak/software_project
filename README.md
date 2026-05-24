# Практикум, задание 1

```bash
./deploy.sh
kubectl port-forward svc/custom-app 8080:80
```

```bash
curl http://127.0.0.1:8080/
curl http://127.0.0.1:8080/status
curl -X POST http://127.0.0.1:8080/log -H 'Content-Type: application/json' -d '{"message":"test"}'
curl http://127.0.0.1:8080/logs
```
