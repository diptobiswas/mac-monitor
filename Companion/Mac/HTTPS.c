#include <openssl/ssl.h>
#include <openssl/err.h>
#include <errno.h>
#include <stdbool.h>

static SSL_CTX *context;
bool start_tls(void) {
    context = SSL_CTX_new(TLS_server_method());
    if (!context || !SSL_CTX_set_min_proto_version(context, TLS1_3_VERSION)) return false;
    SSL_CTX_set_num_tickets(context, 0);
    return SSL_CTX_use_certificate_chain_file(context,"server.pem") == 1 &&
           SSL_CTX_use_PrivateKey_file(context,"server.key",SSL_FILETYPE_PEM) == 1 &&
           SSL_CTX_check_private_key(context) == 1;
}
static _Thread_local int last_failure;
static _Thread_local int phase;
int handshake_phase(void) { return phase; }
int handshake_status(void) { return last_failure; }
void *open_tls(int fd) {
    ERR_clear_error();
    SSL *s = SSL_new(context);
    int rc = s && SSL_set_fd(s, fd) ? SSL_accept(s) : -1;
    if (rc != 1) {
        int reason = ERR_GET_REASON(ERR_peek_last_error());
        last_failure = reason ? reason : -errno;
        phase = s ? SSL_get_state(s) : -1;
        SSL_free(s);
        return NULL;
    }
    return s;
}
void close_tls(void *s) { SSL_shutdown(s); SSL_free(s); }
int read_tls(void *s, void *data, int length) { return SSL_read(s, data, length); }
bool write_tls(void *s, const void *data, int length) { return SSL_write(s, data, length) == length; }
