# Roteiro de testes - Guess Game no Kubernetes

Passo a passo para conferir se a solução atende a todos os requisitos da Tarefa 2. Cada seção indica o requisito testado e o resultado esperado (✅).

Os comandos estão em **bash** (VM do curso / Linux). Para rodar no **Windows (PowerShell)**, veja a seção [Executando no PowerShell](#executando-no-powershell-windows) no final.

## Sumário

- [0. Ambiente limpo](#0-ambiente-limpo)
- [1. Objetos em /k8s](#1-objetos-em-k8s)
- [2. Cluster k3d](#2-cluster-k3d)
- [3. Instalação com Helm](#3-instalação-com-helm)
- [4. Imagens do Docker Hub do aluno](#4-imagens-do-docker-hub-do-aluno)
- [5. Acesso pela porta do frontend](#5-acesso-pela-porta-do-frontend)
- [6. Componentes descritos na documentação](#6-componentes-descritos-na-documentação)
- [7. HPA no backend](#7-hpa-no-backend)
- [8. Resiliência](#8-resiliência)
- [9. Persistência do banco](#9-persistência-do-banco)
- [10. Atualização e rollback](#10-atualização-e-rollback)
- [11. Conferência do README](#11-conferência-do-readme)
- [12. Limpeza](#12-limpeza)
- [Resumo: requisito × teste](#resumo-requisito--teste)
- [Executando no PowerShell (Windows)](#executando-no-powershell-windows)

---

## 0. Ambiente limpo

Simula uma máquina sem nada da aplicação: sem cluster e sem as imagens no cache local.

```bash
k3d cluster delete guess-game 2>/dev/null
docker rmi igoryuri87/guess-game-backend:1.0 igoryuri87/guess-game-frontend:1.0 2>/dev/null
cd /tmp && rm -rf teste-k8s
git clone https://github.com/igoryuri/Trabalho-pr-tico-Unidade-2-Kubernetes.git teste-k8s
cd teste-k8s
```

Ferramentas necessárias:

```bash
docker version && k3d version && kubectl version --client && helm version
```

Se o `helm` não estiver instalado, use o comando de instalação do [README](README.md#pré-requisitos).

## 1. Objetos em /k8s

> Requisito: *"Manifestos, Charts, kustomize, qualquer objeto para aplicação deve estar em /k8s"*

```bash
find k8s -type f
```

✅ Lista `k8s/k3d-cluster.yaml` e o chart `k8s/guess-game/` (`Chart.yaml`, `values.yaml`, `templates/`).

## 2. Cluster k3d

> Requisito: *"deve ser utilizado o k3d"*

```bash
k3d cluster create --config k8s/k3d-cluster.yaml
kubectl get nodes
```

✅ Três nós `Ready` (1 server + 2 agents).

## 3. Instalação com Helm

> Requisito: *"Avaliarei com bônus o uso de Helm Charts"*

```bash
helm install guess-game k8s/guess-game -n guess-game --create-namespace
kubectl get pods -n guess-game -w
```

✅ Em 1 a 2 minutos os 4 pods ficam `Running 1/1` com `RESTARTS 0`. Os backends passam por `Init:0/1` enquanto aguardam o banco, o que é esperado. Saia com `Ctrl+C`.

```bash
helm list -n guess-game
```

✅ Release `guess-game` com status `deployed`.

## 4. Imagens do Docker Hub do aluno

> Requisito: *"As imagens devem estar disponibilizadas no docker hub DO ALUNO, não pode ser necessário reconstruir as imagens"*

```bash
kubectl get events -n guess-game | grep Pulled
```

✅ Aparecem `Successfully pulled image "igoryuri87/guess-game-backend:1.0"` e `"igoryuri87/guess-game-frontend:1.0"`: as imagens vieram do Docker Hub, sem build local.

Os repositórios devem abrir em uma aba anônima do navegador (sem login):

- <https://hub.docker.com/r/igoryuri87/guess-game-backend>
- <https://hub.docker.com/r/igoryuri87/guess-game-frontend>

## 5. Acesso pela porta do frontend

> Requisito: *"O Sistema deve funcionar acessando diretamente a porta do FrontEnd [...] Aceito NodePort"*

```bash
kubectl get svc -n guess-game
curl http://localhost:8080/api/health
```

✅ `guess-game-frontend` do tipo `NodePort` (`80:30080`), e o curl responde `{"status":"ok"}`.

No navegador, abra **<http://localhost:8080>** e jogue:

1. Crie um jogo com uma palavra secreta e anote o `game_id`.
2. Faça um palpite errado: ✅ a resposta diz quantas letras estão certas.
3. Faça o palpite certo: ✅ a resposta é `Correct`.

> Usando o navegador do PC hospedeiro (fora da VM), troque `localhost` pelo IP da VM (`ip a`), mantendo a porta `8080`.

## 6. Componentes descritos na documentação

> Requisito: *"A documentação deve trazer descrição dos componentes instalados"*

```bash
kubectl get all,pvc,hpa,configmap,secret -n guess-game
```

✅ Os objetos batem com a tabela [Componentes instalados](README.md#componentes-instalados) do README: StatefulSet e PVC do Postgres, Deployments do backend e do frontend, 3 Services, HPA, 2 ConfigMaps e o Secret.

## 7. HPA no backend

> Requisito: *"AutoScale com HPA deve ser implementado para o backend"*

```bash
kubectl get hpa -n guess-game
```

✅ `TARGETS` mostra algo como `cpu: 3%/50%`. Se aparecer `<unknown>`, aguarde cerca de 1 minuto para o metrics-server coletar as métricas.

Gere carga com dois geradores:

```bash
for n in load1 load2; do
  kubectl run $n -n guess-game --image=busybox:1.36 --restart=Never -- \
    sh -c "while true; do wget -q -O- http://guess-game-backend:5000/health >/dev/null; done"
done
kubectl get hpa -n guess-game -w
```

✅ Em cerca de 1 minuto a CPU passa de 50% e `REPLICAS` sobe de **2 para 5**. Confira com `kubectl get pods -n guess-game`.

Pare a carga:

```bash
kubectl delete pod load1 load2 -n guess-game
kubectl get hpa -n guess-game -w
```

✅ Depois de 1 a 2 minutos, as réplicas voltam para **2**.

## 8. Resiliência

> Pods que falham ou são removidos devem ser recriados automaticamente.

```bash
kubectl delete pod -n guess-game -l app.kubernetes.io/component=backend --wait=false
kubectl delete pod -n guess-game -l app.kubernetes.io/component=frontend --wait=false
kubectl get pods -n guess-game -w
```

✅ Pods novos são criados sozinhos e ficam `1/1`, e o jogo volta a abrir no navegador.

## 9. Persistência do banco

1. Crie um jogo no navegador e anote o `game_id`.
2. Apague o pod do banco:

   ```bash
   kubectl delete pod guess-game-postgres-0 -n guess-game
   kubectl get pods -n guess-game -w
   ```

   ✅ O Postgres volta. Os backends reiniciam **uma vez** sozinhos, porque a liveness probe detecta que a conexão com o banco foi perdida. Leva menos de 1 minuto.
3. Faça um palpite com o mesmo `game_id`: ✅ o jogo continua existindo.

Teste mais forte, desinstalando a aplicação inteira:

```bash
helm uninstall guess-game -n guess-game
kubectl get pvc -n guess-game
helm install guess-game k8s/guess-game -n guess-game
```

✅ O PVC `data-guess-game-postgres-0` continua existindo após o `uninstall` e, depois que os pods sobem, o mesmo `game_id` ainda funciona.

## 10. Atualização e rollback

Simula uma atualização para uma versão inexistente:

```bash
helm upgrade guess-game k8s/guess-game -n guess-game --reuse-values --set frontend.image.tag=9.9
kubectl get pods -n guess-game
```

✅ O pod novo fica em `ImagePullBackOff`, mas o antigo **continua atendendo** (o jogo segue abrindo): o rolling update não derruba a aplicação.

Volta para a versão anterior:

```bash
helm history guess-game -n guess-game
helm rollback guess-game -n guess-game
kubectl get pods -n guess-game
```

✅ O pod com problema é removido e fica apenas o da versão `1.0`.

## 11. Conferência do README

> Requisito: *"O sistema deve funcionar seguindo a documentação do README, se não funcionar sem correções, a nota máxima é de 70%"*

- [ ] A URL (<http://localhost:8080>) aparece logo no início do README.
- [ ] Todos os comandos usados acima estão no README e funcionaram **sem nenhuma correção**.
- [ ] A descrição de cada componente instalado está presente.

## 12. Limpeza

```bash
k3d cluster delete guess-game
```

---

## Resumo: requisito × teste

| Requisito | Passo | Resultado esperado |
|---|---|---|
| Funcionar pela porta do frontend (NodePort aceito) | 5 | Jogo funcionando em `localhost:8080` |
| HPA no backend | 7 | Réplicas sobem de 2 para 5 e voltam para 2 |
| Utilizar o k3d | 2 | 3 nós `Ready` |
| Imagens no Docker Hub do aluno, sem rebuild | 0, 4 | `Pulled igoryuri87/...`, repositórios públicos |
| Helm Chart (bônus) | 3, 10 | Install, upgrade e rollback funcionam |
| Documentação descreve os componentes | 6, 11 | A tabela do README bate com o cluster |
| Funcionar seguindo o README sem correções | 0 a 11 | Nenhum comando precisou de ajuste |
| Objetos de aplicação em `/k8s` | 1 | Só `k8s/` é aplicado |

---

## Executando no PowerShell (Windows)

Os resultados esperados são os mesmos; só a sintaxe muda. No PowerShell 5.1:

- `2>/dev/null` vira `2>$null` (ou simplesmente remova);
- `&&` não existe: use `;` ou rode um comando por linha;
- `curl` é um apelido de `Invoke-WebRequest`: use **`curl.exe`**;
- `grep` vira `Select-String` e `find` vira `Get-ChildItem`.

### 0. Ambiente limpo

```powershell
k3d cluster delete guess-game
docker rmi igoryuri87/guess-game-backend:1.0 igoryuri87/guess-game-frontend:1.0
cd $env:TEMP
Remove-Item -Recurse -Force teste-k8s -ErrorAction SilentlyContinue
git clone https://github.com/igoryuri/Trabalho-pr-tico-Unidade-2-Kubernetes.git teste-k8s
cd teste-k8s
docker version; k3d version; kubectl version --client; helm version
```

O `docker rmi` pode dar erro se as imagens estiverem em uso ou não existirem. Pode ignorar.

### 1. Objetos em /k8s

```powershell
Get-ChildItem -Recurse -File k8s | Select-Object FullName
```

### 2 e 3. Cluster e Helm

```powershell
k3d cluster create --config k8s/k3d-cluster.yaml
kubectl get nodes
helm install guess-game k8s/guess-game -n guess-game --create-namespace
kubectl get pods -n guess-game -w
helm list -n guess-game
```

### 4. Imagens do Docker Hub

```powershell
kubectl get events -n guess-game | Select-String Pulled
```

### 5. Acesso

```powershell
kubectl get svc -n guess-game
curl.exe http://localhost:8080/api/health
```

Depois abra <http://localhost:8080> no navegador e jogue.

### 6. Componentes

```powershell
kubectl get all,pvc,hpa,configmap,secret -n guess-game
```

### 7. HPA

```powershell
kubectl get hpa -n guess-game
foreach ($n in "load1","load2") {
  kubectl run $n -n guess-game --image=busybox:1.36 --restart=Never -- sh -c "while true; do wget -q -O- http://guess-game-backend:5000/health >/dev/null; done"
}
kubectl get hpa -n guess-game -w
```

O `>/dev/null` permanece porque está dentro do texto executado pelo Linux do pod, não pelo PowerShell. Quando as réplicas chegarem a 5, pressione `Ctrl+C` e pare a carga:

```powershell
kubectl delete pod load1 load2 -n guess-game
kubectl get hpa -n guess-game -w
```

### 8. Resiliência

```powershell
kubectl delete pod -n guess-game -l app.kubernetes.io/component=backend --wait=false
kubectl delete pod -n guess-game -l app.kubernetes.io/component=frontend --wait=false
kubectl get pods -n guess-game -w
```

### 9. Persistência

Crie um jogo no navegador, anote o `game_id` e rode:

```powershell
kubectl delete pod guess-game-postgres-0 -n guess-game
kubectl get pods -n guess-game -w
```

Quando tudo estiver `1/1` de novo, dê um palpite com o mesmo `game_id`. Teste mais forte:

```powershell
helm uninstall guess-game -n guess-game
kubectl get pvc -n guess-game
helm install guess-game k8s/guess-game -n guess-game
```

### 10. Atualização e rollback

```powershell
helm upgrade guess-game k8s/guess-game -n guess-game --reuse-values --set frontend.image.tag=9.9
kubectl get pods -n guess-game
helm history guess-game -n guess-game
helm rollback guess-game -n guess-game
kubectl get pods -n guess-game
```

### 12. Limpeza

```powershell
k3d cluster delete guess-game
```
