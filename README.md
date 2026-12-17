# Guess Game - Kubernetes (k3d + Helm)

Jogo de adivinhação desenvolvido em Flask e React, utilizando PostgreSQL para persistência dos dados, executado em **Kubernetes (k3d)** e instalado com um **Helm Chart**.

Este trabalho reimplementa a Tarefa 1 (Docker Compose) usando os conceitos do Kubernetes. A aplicação original é a disponibilizada pelo professor em <https://github.com/fams/guess_game>. **O código-fonte da aplicação não foi alterado**: o trabalho está todo na infraestrutura (imagens, chart e cluster).

## URL da aplicação

Após seguir o passo a passo abaixo, acesse:

**<http://localhost:8080>**

A porta `8080` do host é mapeada pelo k3d para o **NodePort `30080`** do Service do frontend. As chamadas da API passam pelo mesmo endereço (`http://localhost:8080/api/...`).

## Sumário

- [Resumo dos requisitos](#resumo-dos-requisitos)
- [Arquitetura](#arquitetura)
- [Componentes instalados](#componentes-instalados)
- [Estrutura do repositório](#estrutura-do-repositório)
- [Como instalar e executar](#como-instalar-e-executar)
- [Como jogar](#como-jogar)
- [Autoscaling (HPA)](#autoscaling-hpa)
- [Atualização e rollback](#atualização-e-rollback)
- [Resiliência e persistência](#resiliência-e-persistência)
- [Imagens no Docker Hub](#imagens-no-docker-hub)
- [Decisões de design](#decisões-de-design)
- [Comandos úteis](#comandos-úteis)
- [Remoção](#remoção)
- [Roteiro de testes (TESTES.md)](TESTES.md)

## Resumo dos requisitos

| Requisito | Como foi atendido |
|---|---|
| Funcionar acessando a porta do frontend | Service `NodePort 30080` + mapeamento `8080:30080` no k3d → <http://localhost:8080> |
| HPA no backend | `HorizontalPodAutoscaler` (autoscaling/v2), 2 a 5 réplicas, alvo de 50% de CPU |
| Rodar no k3d | Cluster definido em `k8s/k3d-cluster.yaml` |
| Imagens no Docker Hub do aluno, sem rebuild | `igoryuri87/guess-game-backend:1.0` e `igoryuri87/guess-game-frontend:1.0` |
| Helm Chart (bônus) | Chart `k8s/guess-game` |
| Objetos de aplicação em `/k8s` | `k8s/k3d-cluster.yaml` e `k8s/guess-game/**` |

## Arquitetura

```text
                       Usuário (navegador)
                               |
                               |  http://localhost:8080
                               v
                 +---------------------------+
                 | k3d load balancer (host)  |   8080 -> 30080
                 +-------------+-------------+
                               |
                               v
           Service guess-game-frontend (NodePort 30080 -> 80)
                               |
                               v
                 +---------------------------+
                 | Pod frontend (NGINX)      |
                 |  - arquivos do React      |
                 |  - proxy reverso /api/    |
                 +-------------+-------------+
                               |  /api/*
                               v
           Service guess-game-backend (ClusterIP :5000)
              balanceamento entre os pods (kube-proxy)
                     |                 |              ...
                     v                 v
               +-----------+     +-----------+
               | Pod Flask |     | Pod Flask |  <-- HPA: 2 a 5 réplicas
               +-----+-----+     +-----+-----+
                     |                 |
                     +--------+--------+
                              v
           Service guess-game-postgres (ClusterIP :5432)
                              |
                              v
                 +---------------------------+
                 | StatefulSet postgres (1)  |
                 +-------------+-------------+
                               |
                               v
             PVC data-guess-game-postgres-0 (local-path, 1Gi)
```

## Componentes instalados

Todos os objetos ficam no namespace `guess-game` e são criados pelo Helm Chart (release `guess-game`).

| Objeto | Tipo | Função |
|---|---|---|
| `guess-game-postgres` | **Secret** | Usuário, senha e nome do banco. Usado pelo Postgres (`POSTGRES_*`) e pelo backend (`FLASK_DB_*`). |
| `guess-game-postgres` | **StatefulSet** | 1 pod do PostgreSQL 16, com identidade estável e probes `pg_isready`. |
| `data-guess-game-postgres-0` | **PersistentVolumeClaim** | Volume persistente de 1Gi (StorageClass `local-path` do k3s) montado em `/var/lib/postgresql/data`. Criado pelo `volumeClaimTemplates`. |
| `guess-game-postgres` | **Service (ClusterIP)** | Nome DNS estável do banco (`guess-game-postgres:5432`), acessível só dentro do cluster. |
| `guess-game-backend` | **ConfigMap** | Configuração não sensível do Flask: `FLASK_APP`, `FLASK_DB_TYPE=postgres`, `FLASK_DB_HOST`, `FLASK_DB_PORT`. |
| `guess-game-backend` | **Deployment** | Pods da aplicação Flask (`igoryuri87/guess-game-backend`). Tem *initContainer* que espera o Postgres, *readiness probe* em `/health`, *liveness probe* que verifica a conexão com o banco e `requests/limits` de CPU e memória. |
| `guess-game-backend` | **Service (ClusterIP)** | Distribui as requisições entre todas as réplicas do backend (substitui o `upstream` do NGINX da Tarefa 1). |
| `guess-game-backend` | **HorizontalPodAutoscaler** | Ajusta o número de réplicas do backend entre 2 e 5 conforme o uso de CPU (alvo 50%). |
| `guess-game-frontend` | **ConfigMap** | `default.conf` do NGINX para o Kubernetes: serve o React e faz proxy de `/api/` para o Service do backend. |
| `guess-game-frontend` | **Deployment** | Pod NGINX com o build do React (`igoryuri87/guess-game-frontend`), com o ConfigMap montado em `/etc/nginx/conf.d` e um *initContainer* que espera o DNS do Service do backend (o NGINX não sobe se não resolver o nome). |
| `guess-game-frontend` | **Service (NodePort)** | Expõe o frontend na porta `30080` dos nós do cluster. |

Componentes do próprio k3s/k3d utilizados (já vêm instalados, nada a fazer):

- **metrics-server**: fornece as métricas de CPU/memória que o HPA consulta.
- **local-path-provisioner** (StorageClass `local-path`): provisiona dinamicamente o volume do PVC do Postgres.
- **CoreDNS**: resolução de nomes dos Services (`guess-game-backend`, `guess-game-postgres`).
- **Load balancer do k3d** (`k3d-guess-game-serverlb`): container que publica a porta `8080` do host e encaminha para o NodePort `30080`.

## Estrutura do repositório

```text
.
|-- k8s/                              # tudo que é aplicado no Kubernetes
|   |-- k3d-cluster.yaml              # definição do cluster k3d (porta 8080 -> 30080)
|   `-- guess-game/                   # Helm Chart
|       |-- Chart.yaml
|       |-- values.yaml               # versões das imagens, réplicas, HPA, recursos, banco...
|       `-- templates/
|           |-- _helpers.tpl          # nomes e labels comuns
|           |-- NOTES.txt             # instruções exibidas após o helm install
|           |-- postgres-secret.yaml
|           |-- postgres-statefulset.yaml
|           |-- postgres-service.yaml
|           |-- backend-configmap.yaml
|           |-- backend-deployment.yaml
|           |-- backend-service.yaml
|           |-- backend-hpa.yaml
|           |-- frontend-configmap.yaml
|           |-- frontend-deployment.yaml
|           `-- frontend-service.yaml
|-- Dockerfile                        # imagem do backend (Tarefa 1, sem alterações)
|-- frontend/Dockerfile               # imagem do frontend React + NGINX (Tarefa 1, sem alterações)
|-- docker-compose.yml / .env         # execução da Tarefa 1 e build/push das imagens
|-- guess/  repository/  run.py       # código original do backend
`-- frontend/src/                     # código original do frontend
```

## Como instalar e executar

### Pré-requisitos

- Docker (já presente na VM do curso)
- [k3d](https://k3d.io) v5+ (já presente na VM do curso)
- kubectl
- [Helm](https://helm.sh) v3 ou v4

Caso o Helm não esteja instalado (Linux):

```shell
curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
helm version
```

> Não é necessário construir imagens: elas são baixadas do Docker Hub (`igoryuri87/...`).

### 1. Clonar o repositório

```shell
git clone https://github.com/igoryuri/Trabalho-pr-tico-Unidade-2-Kubernetes.git
cd Trabalho-pr-tico-Unidade-2-Kubernetes
```

### 2. Criar o cluster k3d

```shell
k3d cluster create --config k8s/k3d-cluster.yaml
kubectl get nodes
```

Cria o cluster `guess-game` (1 server + 2 agents) já com a porta `8080` do host mapeada para o NodePort `30080`. O `kubectl` passa a usar o contexto `k3d-guess-game` automaticamente.

> Se a porta 8080 já estiver em uso na máquina, troque `8080:30080` em `k8s/k3d-cluster.yaml` por outra porta (ex.: `8081:30080`) e acesse por ela.

### 3. Instalar a aplicação com Helm

```shell
helm install guess-game k8s/guess-game -n guess-game --create-namespace
```

### 4. Acompanhar a subida dos pods

```shell
kubectl get pods -n guess-game -w
```

Aguarde todos ficarem `Running` e `1/1` (leva cerca de 1 minuto na primeira vez, por causa do download das imagens). Os backends ficam em `Init:0/1` até o Postgres aceitar conexões — isso é esperado. Saia com `Ctrl+C`.

Para ver todos os objetos:

```shell
kubectl get all,pvc,hpa,configmap,secret -n guess-game
```

### 5. Acessar a aplicação

Abra **<http://localhost:8080>** no navegador.

Teste da API pelo NGINX:

```shell
curl http://localhost:8080/api/health
# {"status":"ok"}
```

#### Alternativa: port-forward

Se o cluster foi criado sem o mapeamento de porta (por exemplo, um cluster k3d já existente), instale o chart normalmente e use:

```shell
kubectl port-forward -n guess-game svc/guess-game-frontend 8080:80
```

e acesse <http://localhost:8080> enquanto o comando estiver rodando.

## Como jogar

1. Acesse <http://localhost:8080>.
2. **Criar um jogo:** informe uma palavra secreta e guarde o `game_id` retornado.
3. **Adivinhar:** informe o `game_id` e a palavra. O backend responde quantas letras estão na posição certa/errada, ou `Correct`.

Pela API:

```shell
curl -X POST http://localhost:8080/api/create -H 'Content-Type: application/json' -d '{"password":"abc"}'
# {"game_id":"tAZiG1PP"}
curl -X POST http://localhost:8080/api/guess/tAZiG1PP -H 'Content-Type: application/json' -d '{"guess":"abc"}'
# {"result":"Correct"}
```

## Autoscaling (HPA)

O backend é escalado pelo `HorizontalPodAutoscaler` `guess-game-backend`:

| Parâmetro (`values.yaml`) | Valor |
|---|---|
| `backend.autoscaling.minReplicas` | 2 |
| `backend.autoscaling.maxReplicas` | 5 |
| `backend.autoscaling.targetCPUUtilizationPercentage` | 50 |
| `backend.resources.requests.cpu` | 100m |
| `backend.autoscaling.scaleDownStabilizationSeconds` | 60 |

O HPA compara o uso de CPU dos pods (via metrics-server) com o `request` de CPU do container. Por isso o Deployment define `resources.requests` — sem ele o HPA não consegue calcular a porcentagem.

Ver o estado do HPA (o `TARGETS` pode mostrar `<unknown>` no primeiro minuto, enquanto o metrics-server coleta as métricas):

```shell
kubectl get hpa -n guess-game
```

### Teste de carga

Em um terminal, gere carga no backend:

```shell
kubectl run load -n guess-game --image=busybox:1.36 --restart=Never -- \
  sh -c "while true; do wget -q -O- http://guess-game-backend:5000/health >/dev/null; done"
```

Em outro terminal, acompanhe:

```shell
kubectl get hpa -n guess-game -w
```

Em menos de 1 minuto o uso de CPU passa de 50% e as réplicas sobem até 5. Resultado obtido nos testes:

```text
NAME                 REFERENCE                       TARGETS         MINPODS   MAXPODS   REPLICAS
guess-game-backend   Deployment/guess-game-backend   cpu: 4%/50%     2         5         2
guess-game-backend   Deployment/guess-game-backend   cpu: 198%/50%   2         5         2
guess-game-backend   Deployment/guess-game-backend   cpu: 359%/50%   2         5         5
```

Encerre a carga; após a janela de estabilização as réplicas voltam para 2:

```shell
kubectl delete pod load -n guess-game
```

## Atualização e rollback

Todas as versões ficam em `k8s/guess-game/values.yaml`:

```yaml
postgres:
  image: { repository: postgres, tag: "16" }
backend:
  image: { repository: igoryuri87/guess-game-backend, tag: "1.0" }
frontend:
  image: { repository: igoryuri87/guess-game-frontend, tag: "1.0" }
```

Para atualizar um componente basta trocar a tag (no `values.yaml` ou com `--set`) e rodar `helm upgrade`. O Kubernetes faz *rolling update*: sobe o pod novo, espera ficar pronto (readiness probe) e só então remove o antigo, sem indisponibilidade.

```shell
# backend
helm upgrade guess-game k8s/guess-game -n guess-game --reuse-values --set backend.image.tag=1.1

# frontend
helm upgrade guess-game k8s/guess-game -n guess-game --reuse-values --set frontend.image.tag=1.1

# banco (atualização minor; os dados ficam no PVC)
helm upgrade guess-game k8s/guess-game -n guess-game --reuse-values --set postgres.image.tag=16.4

# acompanhar
kubectl rollout status deployment/guess-game-backend -n guess-game
```

Histórico e rollback:

```shell
helm history guess-game -n guess-game
helm rollback guess-game 1 -n guess-game   # volta para a revisão 1
```

> Atualizações de versão principal do Postgres (ex.: 16 → 17) mudam o formato dos arquivos do banco e exigem migração (`pg_dump`/`pg_restore`).

Mudanças de configuração (ConfigMap/Secret) também disparam o rolling update automaticamente, porque os Deployments têm anotações `checksum/config` com o hash desses objetos.

## Resiliência e persistência

| Situação | Comportamento |
|---|---|
| Um pod falha ou é apagado | O Deployment/StatefulSet cria outro automaticamente |
| Um backend para de responder em `/health` | A *readiness probe* o retira do Service até voltar |
| Aumento de carga no backend | O HPA cria mais réplicas (até 5) |
| Backend sobe antes do banco | O *initContainer* `wait-for-postgres` segura o início até o `pg_isready` responder |
| O pod do Postgres é reiniciado | Os dados permanecem no PVC; a *liveness probe* do backend detecta que a conexão com o banco foi perdida e reinicia o container, que reconecta (em menos de 1 minuto) |
| Atualização de versão | Rolling update sem indisponibilidade; `helm rollback` para voltar |

Sobre a *liveness probe* do backend: a aplicação abre **uma única conexão** com o Postgres ao iniciar e não reconecta (comportamento do código original, que não foi alterado). Na Tarefa 1 isso era contornado reiniciando os backends junto com o banco. No Kubernetes, a probe executa um pequeno script Python dentro do container que consulta `pg_stat_activity` e verifica se ainda existe conexão vinda do IP do pod; se não existir, o kubelet reinicia o container.

### Testando a persistência

```shell
# crie um jogo pelo navegador ou pela API e depois:
kubectl delete pod guess-game-postgres-0 -n guess-game
kubectl get pods -n guess-game -w          # o StatefulSet recria o pod; os backends reiniciam 1 vez
kubectl exec -n guess-game guess-game-postgres-0 -- psql -U postgres -c "select * from game;"
```

O jogo criado continua no banco e volta a responder pela aplicação.

## Imagens no Docker Hub

As imagens foram construídas com os mesmos Dockerfiles da Tarefa 1 e publicadas no Docker Hub do aluno:

- <https://hub.docker.com/r/igoryuri87/guess-game-backend> — `igoryuri87/guess-game-backend:1.0` (Python 3.12 / Flask)
- <https://hub.docker.com/r/igoryuri87/guess-game-frontend> — `igoryuri87/guess-game-frontend:1.0` (build React com Node 18 + NGINX 1.27)

O frontend é construído com `REACT_APP_BACKEND_URL=/api`, então o React chama a API no mesmo endereço em que foi carregado e funciona em qualquer host/porta.

Para publicar uma nova versão (apenas para o mantenedor; **não é necessário para executar o trabalho**):

```shell
# ajuste BACKEND_VERSION / FRONTEND_VERSION no .env
docker login
docker compose build backend1 frontend
docker push igoryuri87/guess-game-backend:1.0
docker push igoryuri87/guess-game-frontend:1.0
```

O `docker-compose.yml` da Tarefa 1 continua funcionando (`docker compose up -d`), agora usando os nomes das imagens do Docker Hub.

## Decisões de design

- **Helm Chart** em vez de manifestos soltos: trata todos os objetos como uma unidade, centraliza versões e parâmetros no `values.yaml` e permite `upgrade`/`rollback` com histórico.
- **NodePort + porta do k3d**: atende "acessar diretamente a porta do frontend" sem ingress-controller e sem deixar um `port-forward` aberto.
- **Service ClusterIP para balanceamento**: na Tarefa 1 o NGINX balanceava entre `backend1` e `backend2`. No Kubernetes, o número de réplicas é dinâmico (HPA), então o NGINX aponta para o Service `guess-game-backend` e o kube-proxy distribui entre todos os pods prontos.
- **ConfigMap com o `default.conf` do NGINX**: a configuração da Tarefa 1 usava o DNS do Docker (`127.0.0.11`) e os nomes `backend1/backend2`, que não existem no Kubernetes. Em vez de gerar outra imagem, o ConfigMap substitui o arquivo dentro do pod — a mesma imagem serve aos dois ambientes.
- **StatefulSet + PVC para o Postgres**: identidade estável (`guess-game-postgres-0`) e volume persistente criado por `volumeClaimTemplates`, que sobrevive à remoção do pod e ao `helm upgrade`. `PGDATA` aponta para um subdiretório do volume.
- **Secret para credenciais e ConfigMap para configuração**: separa dados sensíveis dos não sensíveis; o backend recebe ambos via `envFrom` usando o prefixo `FLASK_` que a aplicação já lê (`app.config.from_prefixed_env()`).
- **Requests/limits em todos os containers**: necessários para o HPA e para o scheduler distribuir os pods entre os nós.
- **Código original preservado**: nenhuma alteração em `guess/`, `repository/` ou `frontend/src/`.

## Comandos úteis

```shell
kubectl get all -n guess-game
kubectl get pods -n guess-game -o wide          # em qual nó cada pod está
kubectl logs -n guess-game deploy/guess-game-backend
kubectl logs -n guess-game deploy/guess-game-frontend
kubectl describe hpa guess-game-backend -n guess-game
kubectl top pods -n guess-game                  # consumo de CPU/memória (metrics-server)
helm list -n guess-game
helm get values guess-game -n guess-game
helm template guess-game k8s/guess-game         # ver os manifestos gerados pelo chart
```

## Remoção

```shell
helm uninstall guess-game -n guess-game     # remove a aplicação (o PVC do banco é mantido)
kubectl delete namespace guess-game         # remove também o PVC/dados
k3d cluster delete guess-game               # remove o cluster
```
