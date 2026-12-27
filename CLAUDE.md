# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 概要

[Flux v2](https://fluxcd.io/) を使った Kubernetes クラスタの GitOps リポジトリ。
Talos Linux クラスタ（yh-cluster）の **ランタイム**（インフラ・ワークロード）を宣言的に管理する。

- クラスタ: `yh-cluster`（Talos v1.14.7 / Kubernetes v1.36.7）
- CNI: Cilium（kube-proxy 置き換え + L2 Announcements）
- Flux バージョン: v2.10.1
- GitHub リポジトリ: `ROBO358/homelab-gitops`
- 同期ブランチ: `main`（Flux が 1 分ごとにポーリング）

**Talos machine config、クラスタライフサイクル、および CNI (Cilium) のブートストラップ manifest** は別リポジトリ [`yh-talos`](https://github.com/ROBO358/yh-talos)（ローカル: `~/k8s/talhelper/`）で管理する。

## リポジトリ分担

| 責務 | [yh-talos](https://github.com/ROBO358/yh-talos) | homelab-gitops（ここ） |
|---|---|---|
| Talos machine config | ✓ | |
| クラスタ証明書・シークレット | ✓ | |
| クラスタライフサイクル (bootstrap/upgrade/rebuild) | ✓ | |
| **CNI (Cilium) のブートストラップ manifest** | ✓ | |
| Flux v2 本体・Kustomization | | ✓ |
| **CNI (Cilium) の日常運用** (HelmRelease / CRD) | | ✓ |
| その他インフラ (Ingress, Storage, Secrets 等) | | ✓ |
| アプリケーションワークロード | | ✓ |

### Cilium の管理原則

Cilium は **yh-talos 側で Talos の `inlineManifests` によりブートストラップ**され、クラスタ起動後はこのリポジトリの `HelmRelease` が管理を引き継ぐ。

- **日常の設定変更・バージョン更新はこのリポジトリで行う**（Flux が自動で反映）
- **ただしバージョンは yh-talos の `Taskfile.yml`（`CILIUM_VERSION` 変数）と必ず同期させる**。片方のみ更新すると次回リビルド時に想定外のバージョン変動が発生するため、**両リポジトリを同じ変更単位で更新**する
- Talos の `inlineManifests` は bootstrap 時には存在しないリソースのみ作成するが、`talosctl upgrade-k8s` は既存リソースへ強制適用する。このため HelmRelease の `spec.values` は yh-talos の `cilium/values.yaml` と同一に保つ（詳細は yh-talos の CLAUDE.md）

## ディレクトリ構成

```
clusters/
  yh-cluster/
    flux-system/         # Flux 本体のマニフェスト（flux bootstrap が生成）
      gotk-components.yaml   # Flux コンポーネント一式（直接編集しない）
      gotk-sync.yaml         # GitRepository + flux-system Kustomization（直接編集しない）
      kustomization.yaml     # resources + patches 追記は OK（gotk-*.yaml は編集しない）
      flux-system-root.yaml  # flux-system-root SA + binding（bootstrap、flux-system root が管理）
    cilium.yaml          # Cilium の Flux Kustomization 定義
    gateway-api-crds.yaml  # Gateway API CRDs の Flux Kustomization 定義
    external-secrets.yaml  # ESO の Flux Kustomization 定義
    flux-rbac.yaml         # Flux per-K SA + impersonator RBAC の Kustomization
infrastructure/
  cilium/                # CNI（ブートストラップは yh-talos 側の inlineManifests）
    controller/          # HelmRepository / HelmRelease
    config/              # CiliumLoadBalancerIPPool / CiliumL2AnnouncementPolicy
  gateway-api-crds/      # Gateway API v1.6.3 標準 CRDs
  external-secrets/      # External Secrets Operator
    controller/          # Namespace / HelmRepository / HelmRelease
    config/              # ClusterSecretStore（1Password SDK）
  longhorn/              # Longhorn 永続ストレージ
    controller/          # Namespace (pod-security: privileged) / HelmRepository / HelmRelease
  talos-backup/          # etcd のバックアップ（CronJob → Cloudflare R2）。Talos API の利用は yh-talos がこの namespace だけに許可する
  cert-manager/          # TLS 証明書自動発行（Let's Encrypt DNS-01 / Cloudflare）
    controller/          # Namespace / HelmRepository / HelmRelease
    config/              # ExternalSecret（Cloudflare Token）/ ClusterIssuer x2
  dex/                   # OIDC IdP bridge（GitHub connector、dex.yh.k8s.tsuru.run）
    controller/          # Namespace / HelmRepository / HelmRelease
    config/              # ExternalSecret（GitHub OAuth client）/ Certificate / Gateway / HTTPRoute / HTTPRoute(tunnel)
  cloudflare-gateway/    # Cloudflare Tunnel via pl4nty/cloudflare-kubernetes-gateway v0.10.2
    controller/          # Namespace (baseline) / GitRepository (pl4nty v0.10.2)
    config/              # ExternalSecret(cloudflare) / GatewayClass / Gateway(yh-cluster) / ReferenceGrant
  rbac-humans/           # 人間ユーザー向け RBAC（OIDC subject → ClusterRole binding）
                         # ClusterRoleBinding: ROBO358(preferred_username) → view
  flux-rbac/             # Flux RBAC（per-Kustomization SA + impersonator）
                         # ClusterRole flux-impersonator / flux-<name> SA / scoped ClusterRole binding
  cilium/controller/sa.yaml          # helm-cilium SA + binding（kube-system、helm-controller が impersonate）
  cert-manager/controller/sa.yaml    # helm-cert-manager SA + binding（cert-manager）
  dex/controller/sa.yaml             # helm-dex SA + binding（dex）
  external-secrets/controller/sa.yaml # helm-external-secrets SA + binding（external-secrets）
  longhorn/controller/sa.yaml        # helm-longhorn SA + binding（longhorn-system）
apps/
  kustomization.yaml     # resources: [<app>/] — 1 行追記で app を追加
  <app>/                 # ★ app 1 つにつき 1 ディレクトリ（境界の最小単位）
    kustomization.yaml
    namespace.yaml       # Namespace + PodSecurity label（platform が所有）
    rbac.yaml            # flux-<app> SA + flux-<app>-role + RoleBinding（自分の namespace だけ）
    referencegrant.yaml  # cloudflare-gateway ns: allow HTTPRoute from <app> ns
    source.yaml          # GitRepository(<app>-k8s) + Flux Kustomization(<app>)
```

`clusters/yh-cluster/` が Flux の sync パス。ここに Kustomization を追加すると Flux が自動で適用する。

### infrastructure/ vs apps/ の責任分界

| レイヤ | 内容 | 配置先 |
|---|---|---|
| **trust** | SA / ClusterRole / Binding | `apps/<app>/rbac.yaml` |
| **cross-ns 同意** | ReferenceGrant | `apps/<app>/referencegrant.yaml` |
| **テナンシ単位** | Namespace + PodSecurity | `apps/<app>/namespace.yaml` |
| **app 同一性** | GitRepository / Flux Kustomization | `apps/<app>/source.yaml` |
| **コンテンツ** | Deployment / Service / PVC / ESO 等 | `<app>-k8s/manifests/`（app リポ） |

`apps/<app>/` は `flux-system-root`（cluster-admin）で apply される。app の workload manifest は `flux-<app>`（scoped SA）で apply される。これにより、RBAC boundary の定義はプラットフォームが保持しつつ、workload 変更は app リポ内で完結する。

**K8s RBAC の単調性（monotonicity）制約により、app リポ側に SA/ClusterRole/Binding を置くことはできない**。SA 作成権限を委譲した瞬間に tenant が自分を cluster-admin に昇格できるため、RBAC 境界の定義は必ずプラットフォーム側（homelab-gitops）に置く。

## 重要な規則

- `clusters/yh-cluster/flux-system/` 以下の `gotk-*.yaml` は **flux が生成するため直接編集しない**
  - ただし `kustomization.yaml` の `resources` / `patches` セクションは編集 OK（Deployment args 追加、Kustomization SA パッチ等）
- 新しいインフラを追加するときは `infrastructure/<name>/` にマニフェストを置き、`clusters/yh-cluster/<name>.yaml` に Kustomization を追加する
- `dependsOn` で依存関係を明示する（例: cilium-config は cilium に依存）
- `prune: true` がデフォルト。削除したリソースは自動で Kubernetes からも消える

### 新しい Flux Kustomization を追加するときの手順（Phase B 以降）

RBAC Phase B 導入後、新しい Kustomization を追加する際は以下の手順が必要:

1. `infrastructure/flux-rbac/applier-serviceaccounts.yaml` に SA を追加:
   ```yaml
   apiVersion: v1
   kind: ServiceAccount
   metadata:
     name: flux-<component-name>
     namespace: flux-system
     labels:
       app.kubernetes.io/part-of: flux-rbac
   ```

2. `infrastructure/flux-rbac/applier-clusterrolebindings.yaml` に ClusterRoleBinding を追加:
   ```yaml
   apiVersion: rbac.authorization.k8s.io/v1
   kind: ClusterRoleBinding
   metadata:
     name: flux-<component-name>-applier
     labels:
       app.kubernetes.io/part-of: flux-rbac
   subjects:
     - kind: ServiceAccount
       name: flux-<component-name>
       namespace: flux-system
   roleRef:
     apiGroup: rbac.authorization.k8s.io
     kind: ClusterRole
     name: cluster-admin
   ```

3. `clusters/yh-cluster/<component>.yaml` の Kustomization に設定を追加:
   ```yaml
   spec:
     serviceAccountName: flux-<component-name>
     dependsOn:
       - name: flux-rbac
       # ... 他の依存関係
   ```

4. `flux-system-root.yaml` は flux-system root Kustomization が直接管理する bootstrap SA。flux-rbac 自体と root Kustomization が使用する。新しいコンポーネントはこれを使わず、専用 SA を作成する。

### 新しい HelmRelease を追加するときの手順（Phase B-Next/1 以降）

RBAC Phase B-Next/1 導入後、helm-controller は per-HelmRelease SA を impersonate する。新しい HelmRelease を追加する際は以下の手順が必要:

1. `infrastructure/<component>/controller/sa.yaml` を作成（SA は HelmRelease と**同じ namespace**に配置）:
   ```yaml
   apiVersion: v1
   kind: ServiceAccount
   metadata:
     name: helm-<chart>
     namespace: <hr-namespace>
     labels:
       app.kubernetes.io/part-of: flux-rbac
   ---
   apiVersion: rbac.authorization.k8s.io/v1
   kind: ClusterRoleBinding
   metadata:
     name: helm-<chart>-applier
     labels:
       app.kubernetes.io/part-of: flux-rbac
   subjects:
     - kind: ServiceAccount
       name: helm-<chart>
       namespace: <hr-namespace>
   roleRef:
     apiGroup: rbac.authorization.k8s.io
     kind: ClusterRole
     name: cluster-admin
   ```

2. `infrastructure/<component>/controller/kustomization.yaml` の resources に `sa.yaml` を追加（`helmrelease.yaml` より前に列挙）:
   ```yaml
   resources:
     - namespace.yaml
     - helmrepository.yaml
     - sa.yaml         # ← helmrelease.yaml より前
     - helmrelease.yaml
   ```

3. `infrastructure/<component>/controller/helmrelease.yaml` の spec に `serviceAccountName` を設定:
   ```yaml
   spec:
     interval: 10m
     serviceAccountName: helm-<chart>   # ← 必須（これがないと reconcile 失敗）
     releaseName: <chart>
     ...
   ```

**重要:** `serviceAccountName` を設定しないと、Phase B-Next/1 以降は helm-controller が permissions なしで動き reconcile が失敗する。必ず設定すること。

**SA の配置先注意:** SA は `infrastructure/flux-rbac/` ではなく各 component の `controller/` に置く。理由: flux-rbac が先に実行されるが、対象 namespace はコンポーネント自体が作成するため、flux-rbac 実行時には namespace が存在せず SA 作成が失敗する。

### Cilium HelmRelease 変更後の手動再起動

Cilium の Helm チャート（1.20.5 時点）は DaemonSet・Operator Deployment いずれにも **checksum アノテーションがない**。
そのため `values` を変更した HelmRelease を push しても Pod は自動再起動されず、古い設定のまま動き続ける。

**HelmRelease を変更したら必ず以下を実行すること:**

| 変更内容 | 実行コマンド |
|---|---|
| agent のみ影響する設定（WireGuard 等） | `task cilium:restart` |
| operator も影響する設定（L2 Announcements 等） | `task cilium:restart-all` |

変更が反映されているかは agent ログで確認する（ConfigMap の値は desired state であり actual state ではない）:
```bash
kubectl -n kube-system logs -l k8s-app=cilium --since=1m | grep 'enable-l2-announcements\|enable-wireguard'
kubectl -n kube-system logs -l name=cilium-operator --since=1m | grep 'enable-l2-announcements'
```

### ESO onepasswordSDK provider の ExternalSecret 形式

`onepasswordSDK` provider は **2種類** の形式をサポートする。

**① `dataFrom.extract` — アイテムの全フィールドを一括取得（推奨）**

```yaml
spec:
  dataFrom:
    - extract:
        key: <item-name>      # vault: yh-cluster 内のアイテム名
```

同期後の Secret キーは 1Password のフィールドラベルと一致する（Password アイテムなら `password`）。

**② `data[].remoteRef` — 特定フィールドのみ取得**

`key` は `<item>/<field>` 形式（スラッシュ区切り）。`property` フィールドは**使わない**。

```yaml
spec:
  data:
    - secretKey: my-password
      remoteRef:
        key: <item-name>/password   # "item/field" 形式
```

**よくある誤り:** `key: <item-name>` + `property: <field>` の組み合わせはエラーになる（provider が op:// URI を要求するエラーを返す）。

### Helm chart の Capabilities 制約

Flux の helm-controller は HelmRelease upgrade 時に **新規インストールした CRD を `.Capabilities.APIVersions` で検出できない**場合がある。
Cilium の `gatewayAPI.gatewayClass.create` はデフォルト `"auto"`（CRD 存在時のみ作成）のため、GatewayClass が生成されないことがある。

**対処:** `gatewayAPI.gatewayClass.create: "true"` を明示して常に作成させる（現在の設定済み）。
新しい CRD に依存する Helm chart 設定を追加する際は同様に `auto` を避けること。

## ネットワーク情報

| 用途 | 値 |
|---|---|
| クラスタ API VIP | 192.168.1.200:6443 |
| LoadBalancer IP プール | 192.168.1.100 - 192.168.1.199 |
| L2 広告インターフェース | `enp1s0` |

## よく使うコマンド

すべての操作は `task` (Taskfile) 経由で行う。

```bash
task                        # タスク一覧
task flux:bootstrap         # Flux を GitHub bootstrap（rebuild 後の初回のみ）
task flux:status            # GitRepository / Kustomization / HelmRelease の状態確認
task flux:reconcile         # push 直後に手動で sync を強制
task flux:logs              # Flux エラーログを tail
task flux:uninstall         # Flux を削除（緊急時のみ）
task cilium:restart         # Cilium DaemonSet のみ rolling restart（ConfigMap 変更後）
task cilium:restart-all     # Cilium DaemonSet + Operator を rolling restart（L2 等全機能変更後）
task verify:cluster         # nodes + cilium / coredns pods
task verify:cilium          # Cilium adoption annotation / status / feature flags
task verify:encryption      # WireGuard 暗号化ステータス
task verify:hubble          # Hubble Relay / UI pods
task verify:l2              # CiliumLoadBalancerIPPool / CiliumL2AnnouncementPolicy
task verify:gateway         # Gateway API CRDs / GatewayClass / cilium-envoy DS
task verify:eso             # ESO pods + ClusterSecretStore Ready status
task verify:cert-manager    # cert-manager pods + ClusterIssuers Ready status
task test:cert-manager      # LE staging DNS-01 smoke test（1-3 分、最大 6 分）
task verify:external-dns    # external-dns pods + ExternalSecret + managed HTTPRoutes 確認
task verify:dex             # Dex pods / Certificate / Gateway / HTTPRoute 状態
task test:dex               # OIDC discovery endpoint + TLS cert issuer 確認
task oidc:setup             # kubeconfig に oidc user / oidc@yh-cluster context を追加（krew oidc-login 要）
task verify:oidc            # OIDC ClusterRoleBinding + kube-apiserver OIDC フラグ確認
task test:oidc              # E2E: oidc@yh-cluster で pod 取得 OK / secret・create は Forbidden
task longhorn:ui            # Longhorn UI を http://localhost:8080 に port-forward（Ctrl-C で停止）
task verify:longhorn        # Longhorn pods / StorageClass / nodes 状態確認
task test:longhorn          # PVC → Pod → 書き込み → 読み出しの E2E 確認
task test:lb                # nginx LB デプロイ → EXTERNAL-IP 取得 → curl → cleanup
task test:gateway           # nginx + Gateway + HTTPRoute → EXTERNAL-IP 取得 → curl → cleanup
task test:eso               # ExternalSecret -> Secret 同期確認（1Password yh-cluster vault）
task eso:bootstrap-secret   # onepassword-token Secret を 1Password から作成（rebuild 後の初回のみ）
task test:flux-rbac         # 全 helm chart SA / flux controller SA の権限スコープ確認
task admin:verify-break-glass     # break-glass kubeconfig が 1Password に存在するか確認
task admin:break-glass            # 1Password から admin kubeconfig を取得して ~/.kube/config にマージ（緊急時のみ）
task admin:delete-local-admin     # ~/.kube/config から admin context/user を全削除（break-glass 確認後に実行）
task admin:save-kubeconfig        # 現在の admin@yh-cluster kubeconfig を 1Password に保存（認証情報ローテーション後）
```

### Longhorn 前提条件（yh-talos 側）

Longhorn は以下の yh-talos 側設定が前提。**クラスタ再構築時は homelab-gitops より先に yh-talos 側を適用すること。**

| 必要事項 | yh-talos の対応箇所 |
|---|---|
| `siderolabs/iscsi-tools` system extension | `schematic.yaml.tpl`（worker の `systemExtensions`） |
| `siderolabs/util-linux-tools` system extension | 同上 |
| `/var/mnt/longhorn` bind mount | `patches/worker/10-kubelet.yaml.tpl` の `machine.kubelet.extraMounts` |

再構築後の確認:
```bash
# TALOSCONFIG=~/k8s/talhelper/talosconfig（yh-talos で task talosconfig が生成）
talosctl -n 192.168.1.211 -e 192.168.1.211 services | grep ext-iscsid  # Running であること
```

### クラスタ再構築後のチェックリスト

クラスタを再構築（または `flux:uninstall` → `flux:bootstrap`）した後に必要な手動手順:

```bash
# 1. Flux bootstrap（最初の一回のみ）
task flux:bootstrap

# 2. ESO 用 Secret を 1Password から投入（Flux 管理外の唯一の手動手順）
#    前提: op CLI がインストール済み・サインイン済み（op signin）
task eso:bootstrap-secret

# 3. Flux が全コンポーネントを同期するまで待つ
task flux:status

# 4. Gateway API の CRD が入ったら Cilium を再起動する
#    （再構築では Cilium が CRD より先に起動し、cilium-operator は起動時に CRD が無いと Gateway API controller を動かさない）
task cilium:restart-all

# 5. 動作確認
task verify:cilium
task verify:gateway
task verify:eso
```

`task eso:bootstrap-secret` を忘れると `ClusterSecretStore onepassword` が永続的に Not Ready になる（Flux はエラーを出さないが `task verify:eso` で検知できる）。

### 新サービスに TLS を付ける手順

cert-manager（`letsencrypt-prod`）でサービスに TLS 証明書を発行するテンプレート。

1. **DNS A レコードは external-dns が自動作成**（手動不要）
   - HTTPRoute に `spec.hostnames` を設定して push するだけで Cloudflare に A レコードが作られる
   - proxy OFF（灰色雲）は external-dns が自動で設定する（`cloudflare.proxied: false` がデフォルト）
   - Cloudflare に事前登録が必要なのは **CNAME/A レコードではなく DNS ゾーン**のみ（`yh.k8s.tsuru.run` は既存）

2. **Certificate リソースを作成**（各サービスの namespace に配置）
   ```yaml
   apiVersion: cert-manager.io/v1
   kind: Certificate
   metadata:
     name: <svc>-tls
     namespace: <svc-namespace>
   spec:
     secretName: <svc>-tls
     commonName: <svc>.yh.k8s.tsuru.run
     dnsNames: [<svc>.yh.k8s.tsuru.run]
     issuerRef:
       kind: ClusterIssuer
       name: letsencrypt-prod
   ```

3. **Gateway の listener に TLS 設定を追加**
   ```yaml
   listeners:
     - name: https
       port: 443
       protocol: HTTPS
       tls:
         mode: Terminate
         certificateRefs:
           - name: <svc>-tls
   ```

4. **初回は letsencrypt-staging で動作確認してから prod に切り替え**（rate limit 対策）

### OIDC でログインする手順（ローカル一回限りのセットアップ）

前提: krew がインストール済みであること。

```bash
# 1. kubelogin plugin をインストール
kubectl krew install oidc-login

# 2. kubeconfig に oidc user / context を追加
task oidc:setup

# 3. OIDC context でアクセス
#    ブラウザが開くのでGitHubで認証する。http://localhost:8000 へのリダイレクトをkubeloginが受け取り、ログインが完了する
kubectl --context oidc@yh-cluster get pod -A

# 4. E2E 検証（read 許可 / write・Secret 拒否）
task test:oidc
```

OIDC 認証のフロー: `kubectl oidc-login get-token` → ブラウザ → GitHub OAuth → Dex → ID Token (JWT)
  → kube-apiserver が JWKS 検証 → RBAC（`ClusterRoleBinding: oidc-user-robo358-view`）

### Break-Glass admin アクセス手順（緊急時）

通常操作は OIDC context（`oidc@yh-cluster`）で行う。ローカルの admin context は削除済みのため、緊急時は 1Password からの復元が必要。

**準備確認（事前）:**
```bash
task admin:verify-break-glass   # break-glass kubeconfig が 1Password に存在するか確認
```

**緊急アクセス手順:**
```bash
# 方法 A: 1Password から復元（推奨）
task admin:break-glass          # ~/.kube/config に admin@yh-cluster をマージ
kubectl config use-context admin@yh-cluster

# 方法 B: talosctl から直接生成（op CLI が使えない場合）
talosctl kubeconfig --talosconfig ~/k8s/talhelper/talosconfig
kubectl config use-context admin@yh-cluster
```

**認証情報ローテーション後の更新:**
```bash
task admin:save-kubeconfig      # 新しい admin kubeconfig を 1Password に上書き保存
```

**使用後の注意:** admin context での作業が終わったら必ず OIDC context に戻す:
```bash
kubectl config use-context oidc@yh-cluster
```

### yh-talos 側との連携事項

kube-apiserver の OIDC 設定は yh-talos の `patches/control-plane/10-apiserver-oidc.yaml`（`KubeAuthenticationConfig` の `jwt`）で管理している。
homelab-gitops の Dex と連動しており、現在以下が設定済み:

| 項目 | 値 |
|---|---|
| `issuer.url` | `https://dex.yh.k8s.tsuru.run` |
| `issuer.audiences` | `kubelogin` |
| `claimMappings.username` | claim `preferred_username`、prefix なし |
| `claimMappings.groups` | claim `groups`、prefix なし |

Dex の issuer URL や static client ID を変更する場合は yh-talos 側の同設定も合わせて更新し、yh-talos で `task apply:dry-run` → `task apply` を実行すること。

### 新サービスを Cloudflare Tunnel で公開する手順

Cloudflare Tunnel 経由で `<svc>-yh-k8s.tsuru.run` を公開する最小手順。

1. **HTTPRoute を app の config に追加**（VAP がホスト名末尾 `-yh-k8s.tsuru.run` を強制）
   ```yaml
   # infrastructure/<svc>/config/httproute-tunnel.yaml
   apiVersion: gateway.networking.k8s.io/v1
   kind: HTTPRoute
   metadata:
     name: <svc>-tunnel
     namespace: <svc-namespace>
   spec:
     parentRefs:
       - name: yh-cluster
         namespace: cloudflare-gateway
     hostnames:
       - <svc>-yh-k8s.tsuru.run
     rules:
       - backendRefs:
           - name: <svc>
             port: <port>
   ```

2. **`infrastructure/<svc>/config/kustomization.yaml` に追記**

3. **`infrastructure/<svc>/config/` を管理する Flux SA の ClusterRole に `httproutes` CRUD が含まれていることを確認**

4. **push** → pl4nty が自動で Tunnel ingress + DNS CNAME を upsert。**Cloudflare Access が wildcard `*-yh-k8s.tsuru.run` で自動保護**（追加設定不要 = 自分のみアクセス可）

5. **Cilium ネットワークポリシーを更新** — app Pod に対する CiliumNetworkPolicy で `io.kubernetes.pod.namespace: cloudflare-gateway` からのアクセスを許可する（旧 `cloudflared` namespace からのルールを置き換え）

6. **特定 app だけ public 化 / 緩和したい場合**:
   `cloudflare-zero-trust/terraform/apps/<svc>.tf` に specific Access app + policy を追加して `task cf-access:apply`
   （より具体的なホスト名一致が wildcard を上書き）

### Access ライフサイクルの注意

Cloudflare Access policy は **Tunnel / Gateway とは独立した** Cloudflare アカウントリソースで、Terraform で管理する。K8s manifest の削除では消えない。

- HTTPRoute / Gateway を削除しても Access app は残存 → 「最後の砦」として機能（Tunnel 再作成時も自動保護）
- Access app の撤去は明示的に `cloudflare-zero-trust/terraform/apps/<svc>.tf` を削除して `task cf-access:apply`
- Worker probe など Service Token 認証が必要なクライアントは `CF-Access-Client-Id` / `CF-Access-Client-Secret` ヘッダを付与すること（`workers/probe/index.js` 参照）

### 新しいアプリリポジトリを追加する手順（AI 用簡潔版）

詳細な人間向けガイドは `README.md` の「アプリケーションを追加する」節を参照。

1. **app リポを作成**（`ROBO358/<app-name>-k8s`、public/private を選択）
2. **`sample-app-k8s` をテンプレートとして clone**、`src/` を実装差し替え、`manifests/` の hostname / IP / image name を置換
3. **LB IP を採番**（`kubectl get svc -A` で未使用 IP を確認）して `io.cilium/lb-ipam-ips` に設定する。DNS A レコードは external-dns が自動作成するため手動登録不要。
4. **homelab-gitops: `apps/` に 1 ディレクトリ追加**（`infrastructure/flux-rbac/` や `cloudflare-gateway/config/` は触らない）:
   ```bash
   cp -r apps/sample-app apps/<app>
   sed -i 's/sample-app/<app>/g' apps/<app>/*.yaml
   # apps/<app>/source.yaml の url を新リポの URL に変更
   # apps/kustomization.yaml の resources に - <app> を追記
   ```
5. **push → `task flux:reconcile` → `task flux:status` で Ready 確認**
6. **特定 app を public 化したい場合**: `cloudflare-zero-trust/terraform/apps/<app>.tf` を追加して `task cf-access:apply`

**注意点**:
- `apps/<app>/source.yaml` の GitRepository は必ず `namespace: flux-system` に置くこと（`--no-cross-namespace-refs` 制約）
- app リポ側に SA / ClusterRole / Binding を置いてはいけない（RBAC monotonicity 制約 — CLAUDE.md の「責任分界」節参照）
- `apps/<app>/namespace.yaml` で Namespace を作るため、app の `manifests/` には namespace.yaml を置かない
- `apps/<app>/source.yaml` の Kustomization に `dependsOn: apps` を入れてはいけない（`apps` が `wait: false` であっても循環依存になる）
- `monitoring` Kustomization は 15m の health check を定期実行するため `dependsOn: monitoring` は避ける（ServiceMonitor / PrometheusRule の CRD は常に存在する前提でよい）

**nginx-unprivileged を使う場合の必須設定**（`sample-app-k8s` テンプレートに含み済み、別 app でも踏む可能性あり）:
- `securityContext.runAsUser: 101`（UID 101 が nginx-unprivileged のユーザー）
- `securityContext.fsGroup: 101`（Longhorn PVC は root 所有なので pod spec に fsGroup が必要）
- `/usr/share/nginx/html` を `emptyDir` でマウント（image 内は root 所有、entrypoint が書けない）
- Longhorn など RWO PVC を使う場合は `rollingUpdate.maxSurge: 0` を設定すること（`maxSurge > 0` だと新 pod が古い pod より先に起動しようとして PVC attachment で deadlock）
- `strategy.type: Recreate` への後付け変更は、`rollingUpdate` の所有権によって扱いが異なる:
  - **Flux が `rollingUpdate` を所有している場合**（manifest に `rollingUpdate` を明示して apply 済み）: `type: Recreate` + `rollingUpdate: null` で切り替え可能
  - **サーバーが `rollingUpdate` を所有している場合**（`strategy` 未指定で作成した Deployment）: `kubectl patch deploy <name> -n <ns> --type=json -p='[{"op":"remove","path":"/spec/strategy/rollingUpdate"}]'` で除去してから manifest を `type: Recreate` に変更する
  - **新規 app**: 最初の apply 時に `strategy` を明示しておけばサーバーがデフォルト値を書き込まないため、後からいつでも自由に変更できる
  - `maxSurge: 0` は上記の手順を踏まずに同等の挙動を実現するための代替手段（`type: RollingUpdate` のまま）

## インフラ追加の手順

1. `infrastructure/<component>/controller/` に HelmRepository + HelmRelease を作成
2. `infrastructure/<component>/controller/sa.yaml` に helm-controller 用 SA + ClusterRoleBinding を作成（上記「新しい HelmRelease を追加するときの手順」参照）
3. HelmRelease に `spec.serviceAccountName: helm-<chart>` を設定
4. `infrastructure/<component>/config/` に設定マニフェストを作成（必要な場合）
5. `clusters/yh-cluster/<component>.yaml` に Flux Kustomization を追加
6. `infrastructure/flux-rbac/` に kustomize-controller 用 SA + ClusterRoleBinding を追加（上記「新しい Flux Kustomization を追加するときの手順」参照）
7. `git add && git commit && git push` → Flux が自動で適用

# Rule for kubectl
When executing `kubectl` commands, you MUST place global flags like `-n` or `--namespace` AFTER the subcommand to pass the security approval list.
- Bad: `kubectl -n kube-system get pods`
- Good: `kubectl get pods -n kube-system`
