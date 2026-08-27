#!/usr/bin/env bash
#
# ssh-key-manager.sh
#
# Gestiona claves SSH para GitHub / GitLab (u otros hosts) y mantiene
# las entradas correspondientes en ~/.ssh/config, de forma que puedas
# tener varias cuentas en el mismo proveedor usando alias de host
# distintos (p.ej. github.com-trabajo, github.com-personal).
#
# Uso:
#   ./ssh-key-manager.sh create   [opciones]
#   ./ssh-key-manager.sh delete   [opciones]
#   ./ssh-key-manager.sh list
#   ./ssh-key-manager.sh help
#
set -euo pipefail

# ---------------------------------------------------------------------------
# Configuración / constantes
# ---------------------------------------------------------------------------
SSH_DIR="${HOME}/.ssh"
SSH_CONFIG="${SSH_DIR}/config"

# Marcadores que delimitan los bloques gestionados por este script dentro
# de ~/.ssh/config. Cada bloque incluye el alias en el propio marcador para
# poder localizarlo y eliminarlo de forma fiable.
BLOCK_BEGIN="# >>> ssh-key-manager:"   # seguido de "<alias> >>>"
BLOCK_END="# <<< ssh-key-manager:"      # seguido de "<alias> <<<"

# ---------------------------------------------------------------------------
# Colores (se desactivan si la salida no es un terminal)
# ---------------------------------------------------------------------------
if [[ -t 1 ]]; then
    C_RESET=$'\033[0m'; C_RED=$'\033[31m'; C_GREEN=$'\033[32m'
    C_YELLOW=$'\033[33m'; C_BLUE=$'\033[34m'; C_BOLD=$'\033[1m'
else
    C_RESET=''; C_RED=''; C_GREEN=''; C_YELLOW=''; C_BLUE=''; C_BOLD=''
fi

info()  { printf '%s[*]%s %s\n' "$C_BLUE"  "$C_RESET" "$*"; }
ok()    { printf '%s[+]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn()  { printf '%s[!]%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
err()   { printf '%s[x]%s %s\n' "$C_RED"   "$C_RESET" "$*" >&2; }
die()   { err "$*"; exit 1; }

# ---------------------------------------------------------------------------
# Ayuda
# ---------------------------------------------------------------------------
usage() {
    cat <<EOF
${C_BOLD}ssh-key-manager${C_RESET} — Gestiona claves SSH y entradas de ~/.ssh/config
para GitHub, GitLab u otros proveedores Git.

${C_BOLD}USO${C_RESET}
    $(basename "$0") create [opciones]
    $(basename "$0") delete [opciones]
    $(basename "$0") list
    $(basename "$0") help

${C_BOLD}COMANDOS${C_RESET}
    create    Crea una nueva clave SSH y su entrada en ~/.ssh/config.
    delete    Elimina una clave SSH existente y su entrada de config.
    list      Lista los alias gestionados por este script.
    help      Muestra esta ayuda.

${C_BOLD}OPCIONES DE 'create'${C_RESET}
    -a, --alias    NOMBRE   Alias del host (p.ej. github.com-trabajo). [requerido]
    -h, --host     HOST     Host real (github.com, gitlab.com). [por defecto: github.com]
    -u, --user     USUARIO  Usuario de login SSH. [por defecto: git]
    -e, --email    EMAIL    Comentario/email para la clave. [por defecto: \$USER@\$HOST]
    -t, --type     TIPO     Tipo de clave: ed25519 | rsa. [por defecto: ed25519]
    -b, --bits     N        Bits (solo para rsa). [por defecto: 4096]
    -f, --force             Sobrescribe la clave si ya existe.

${C_BOLD}OPCIONES DE 'delete'${C_RESET}
    -a, --alias    NOMBRE   Alias del host a eliminar. [requerido]
    -y, --yes               No pedir confirmación.

${C_BOLD}EJEMPLOS${C_RESET}
    # Cuenta personal de GitHub
    $(basename "$0") create -a github.com-personal -e yo@correo.com

    # Cuenta de trabajo en GitHub (segundo alias, mismo proveedor)
    $(basename "$0") create -a github.com-trabajo -e yo@empresa.com

    # GitLab
    $(basename "$0") create -a gitlab.com-personal -h gitlab.com -e yo@correo.com

    # Clonar usando el alias:
    #   git clone git@github.com-trabajo:org/repo.git

    # Eliminar una clave y su entrada de config
    $(basename "$0") delete -a github.com-trabajo
EOF
}

# ---------------------------------------------------------------------------
# Utilidades
# ---------------------------------------------------------------------------
ensure_ssh_dir() {
    if [[ ! -d "$SSH_DIR" ]]; then
        info "Creando ${SSH_DIR}"
        mkdir -p "$SSH_DIR"
        chmod 700 "$SSH_DIR"
    fi
    if [[ ! -f "$SSH_CONFIG" ]]; then
        touch "$SSH_CONFIG"
        chmod 600 "$SSH_CONFIG"
    fi
}

# Comprueba si ya existe un bloque gestionado para el alias dado.
block_exists() {
    local alias="$1"
    grep -qF "${BLOCK_BEGIN} ${alias} >>>" "$SSH_CONFIG" 2>/dev/null
}

# Ruta del fichero de clave para un alias.
key_path_for_alias() {
    printf '%s/id_%s' "$SSH_DIR" "$1"
}

# ---------------------------------------------------------------------------
# create
# ---------------------------------------------------------------------------
cmd_create() {
    local alias="" host="github.com" login="git" email="" \
          ktype="ed25519" bits="4096" force=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -a|--alias) alias="${2:?Falta valor para $1}"; shift 2 ;;
            -h|--host)  host="${2:?Falta valor para $1}";  shift 2 ;;
            -u|--user)  login="${2:?Falta valor para $1}"; shift 2 ;;
            -e|--email) email="${2:?Falta valor para $1}"; shift 2 ;;
            -t|--type)  ktype="${2:?Falta valor para $1}"; shift 2 ;;
            -b|--bits)  bits="${2:?Falta valor para $1}";  shift 2 ;;
            -f|--force) force=1; shift ;;
            *) die "Opción desconocida en 'create': $1" ;;
        esac
    done

    [[ -n "$alias" ]] || die "Debes indicar un alias con -a/--alias"

    case "$ktype" in
        ed25519|rsa) ;;
        *) die "Tipo de clave no soportado: '$ktype' (usa ed25519 o rsa)" ;;
    esac

    [[ -n "$email" ]] || email="${USER}@${host}"

    ensure_ssh_dir

    local key_path; key_path="$(key_path_for_alias "$alias")"

    # ---- Generar la clave ------------------------------------------------
    if [[ -f "$key_path" ]]; then
        if [[ "$force" -eq 1 ]]; then
            warn "Sobrescribiendo clave existente: $key_path"
            rm -f "$key_path" "${key_path}.pub"
        else
            die "Ya existe la clave '$key_path'. Usa -f para sobrescribir o elige otro alias."
        fi
    fi

    if block_exists "$alias" && [[ "$force" -ne 1 ]]; then
        die "Ya existe una entrada en config para el alias '$alias'. Usa -f o 'delete' primero."
    fi

    info "Generando clave $ktype para alias '${C_BOLD}${alias}${C_RESET}'..."
    if [[ "$ktype" == "ed25519" ]]; then
        ssh-keygen -t ed25519 -C "$email" -f "$key_path"
    else
        ssh-keygen -t rsa -b "$bits" -C "$email" -f "$key_path"
    fi
    chmod 600 "$key_path"
    chmod 644 "${key_path}.pub"
    ok "Clave creada: $key_path"

    # ---- Escribir entrada en ~/.ssh/config -------------------------------
    # Si por --force había un bloque previo, lo quitamos antes de reescribir.
    if block_exists "$alias"; then
        remove_block "$alias"
    fi

    {
        printf '\n%s %s >>>\n' "$BLOCK_BEGIN" "$alias"
        printf 'Host %s\n' "$alias"
        printf '    HostName %s\n' "$host"
        printf '    User %s\n' "$login"
        printf '    IdentityFile %s\n' "$key_path"
        printf '    IdentitiesOnly yes\n'
        printf '%s %s <<<\n' "$BLOCK_END" "$alias"
    } >> "$SSH_CONFIG"
    ok "Entrada añadida a $SSH_CONFIG (Host: $alias)"

    # ---- Resumen / siguientes pasos --------------------------------------
    echo
    info "Clave pública (añádela en ${host}):"
    echo "${C_BOLD}$(cat "${key_path}.pub")${C_RESET}"
    echo
    info "Para clonar repos con esta cuenta usa el alias como host:"
    echo "    git clone ${login}@${alias}:usuario/repo.git"
    echo
    info "Probar la conexión:"
    echo "    ssh -T ${login}@${alias}"
}

# ---------------------------------------------------------------------------
# Eliminar un bloque gestionado de ~/.ssh/config
# ---------------------------------------------------------------------------
remove_block() {
    local alias="$1"
    local tmp; tmp="$(mktemp)"
    awk -v b="${BLOCK_BEGIN} ${alias} >>>" -v e="${BLOCK_END} ${alias} <<<" '
        $0 == b { skip = 1; next }
        $0 == e { skip = 0; next }
        skip != 1 { print }
    ' "$SSH_CONFIG" > "$tmp"

    # Elimina líneas en blanco sobrantes al final dejadas por el borrado.
    # (Recorta líneas en blanco finales múltiples a una sola.)
    awk 'BEGIN{blank=0}
         /^[[:space:]]*$/ {blank++; next}
         {while(blank>0){print ""; blank--}; print}
    ' "$tmp" > "${tmp}.2"

    mv "${tmp}.2" "$SSH_CONFIG"
    rm -f "$tmp"
    chmod 600 "$SSH_CONFIG"
}

# ---------------------------------------------------------------------------
# delete
# ---------------------------------------------------------------------------
cmd_delete() {
    local alias="" assume_yes=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -a|--alias) alias="${2:?Falta valor para $1}"; shift 2 ;;
            -y|--yes)   assume_yes=1; shift ;;
            *) die "Opción desconocida en 'delete': $1" ;;
        esac
    done

    [[ -n "$alias" ]] || die "Debes indicar un alias con -a/--alias"

    local key_path; key_path="$(key_path_for_alias "$alias")"
    local has_key=0 has_block=0
    [[ -f "$key_path" ]] && has_key=1
    block_exists "$alias" && has_block=1

    if [[ "$has_key" -eq 0 && "$has_block" -eq 0 ]]; then
        die "No se encontró ninguna clave ni entrada de config para el alias '$alias'."
    fi

    echo "Se va a eliminar para el alias '${C_BOLD}${alias}${C_RESET}':"
    [[ "$has_key"   -eq 1 ]] && echo "  - Clave privada: $key_path"
    [[ "$has_key"   -eq 1 ]] && echo "  - Clave pública: ${key_path}.pub"
    [[ "$has_block" -eq 1 ]] && echo "  - Entrada en:    $SSH_CONFIG"

    if [[ "$assume_yes" -ne 1 ]]; then
        read -r -p "¿Confirmas? [y/N] " ans
        case "$ans" in
            y|Y|yes|YES|s|S|si|SI) ;;
            *) info "Cancelado."; exit 0 ;;
        esac
    fi

    if [[ "$has_key" -eq 1 ]]; then
        rm -f "$key_path" "${key_path}.pub"
        ok "Clave eliminada: $key_path(.pub)"
    fi
    if [[ "$has_block" -eq 1 ]]; then
        remove_block "$alias"
        ok "Entrada eliminada de $SSH_CONFIG"
    fi

    warn "Recuerda eliminar también la clave pública en el proveedor (GitHub/GitLab)."
}

# ---------------------------------------------------------------------------
# list
# ---------------------------------------------------------------------------
cmd_list() {
    [[ -f "$SSH_CONFIG" ]] || { info "No existe $SSH_CONFIG todavía."; return; }

    local aliases
    aliases="$(grep -oP "(?<=^${BLOCK_BEGIN} ).*(?= >>>)" "$SSH_CONFIG" 2>/dev/null || true)"

    if [[ -z "$aliases" ]]; then
        info "No hay alias gestionados por ssh-key-manager."
        return
    fi

    printf '%s%-30s %-18s %-10s %s%s\n' "$C_BOLD" "ALIAS" "HOSTNAME" "USER" "CLAVE" "$C_RESET"
    while IFS= read -r alias; do
        [[ -z "$alias" ]] && continue
        local hostname user key_path keystate
        hostname="$(awk -v a="$alias" '
            $0 == "Host " a {f=1; next}
            f && /^[[:space:]]*HostName/ {print $2; exit}
            f && /^Host / {exit}
        ' "$SSH_CONFIG")"
        user="$(awk -v a="$alias" '
            $0 == "Host " a {f=1; next}
            f && /^[[:space:]]*User/ {print $2; exit}
            f && /^Host / {exit}
        ' "$SSH_CONFIG")"
        key_path="$(key_path_for_alias "$alias")"
        if [[ -f "$key_path" ]]; then keystate="${C_GREEN}ok${C_RESET}"; else keystate="${C_RED}falta${C_RESET}"; fi
        printf '%-30s %-18s %-10s %b\n' "$alias" "${hostname:-?}" "${user:-?}" "$keystate"
    done <<< "$aliases"
}

# ---------------------------------------------------------------------------
# Dispatcher
# ---------------------------------------------------------------------------
main() {
    local cmd="${1:-help}"
    [[ $# -gt 0 ]] && shift || true
    case "$cmd" in
        create)        cmd_create "$@" ;;
        delete|remove) cmd_delete "$@" ;;
        list|ls)       cmd_list "$@" ;;
        help|-h|--help) usage ;;
        *) err "Comando desconocido: $cmd"; echo; usage; exit 1 ;;
    esac
}

main "$@"
