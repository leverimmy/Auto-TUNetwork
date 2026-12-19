#include "WiredHTTP.h"
#include <arpa/inet.h>
#include <curl/curl.h>
#include <pthread.h>
#include <string.h>
#include <sys/socket.h>

struct transfer {
    unsigned index;
    struct sockaddr_in source;
    unsigned char *out;
    size_t capacity, used;
};

// Pin both the route and source address before connect(), even if Wi-Fi is
// the primary service. Never fall back to an unbound socket.
static int bind_wired(void *context, curl_socket_t fd, curlsocktype purpose) {
    struct transfer *t = context;
    if (purpose != CURLSOCKTYPE_IPCXN ||
        setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &t->index, sizeof(t->index)) ||
        bind(fd, (struct sockaddr *)&t->source, sizeof(t->source)))
        return CURL_SOCKOPT_ERROR;
    return CURL_SOCKOPT_OK;
}

static size_t receive_body(char *bytes, size_t size, size_t count, void *context) {
    struct transfer *t = context;
    size_t n = size * count;
    if (n > t->capacity - t->used) return 0;
    memcpy(t->out + t->used, bytes, n);
    t->used += n;
    return n;
}

static pthread_once_t once = PTHREAD_ONCE_INIT;
static CURLcode initialized;
static void init_curl(void) { initialized = curl_global_init(CURL_GLOBAL_DEFAULT); }

int wired_get(const char *url, unsigned index, const char *ipv4, int discovery,
              unsigned char *out, size_t capacity) {
    static const char prefix[] = "https://auth4.tsinghua.edu.cn/";
    if (!index || (discovery ? strcmp(url, "http://login.tsinghua.edu.cn/index_1.html")
                             : strncmp(url, prefix, sizeof(prefix) - 1))) return -1;
    struct transfer t = {
        .index = index, .out = out, .capacity = capacity,
        .source = {.sin_len = sizeof(struct sockaddr_in), .sin_family = AF_INET}
    };
    if (inet_pton(AF_INET, ipv4, &t.source.sin_addr) != 1) return -1;
    pthread_once(&once, init_curl);
    if (initialized != CURLE_OK) return -1;
    CURL *curl = curl_easy_init();
    if (!curl) return -1;
    long status = 0;
    int result = -1;
#define SET(option, value) if (curl_easy_setopt(curl, option, value) != CURLE_OK) goto done
    SET(CURLOPT_URL, url);
    SET(CURLOPT_PROXY, "");
    SET(CURLOPT_FOLLOWLOCATION, 0L);
    SET(CURLOPT_IPRESOLVE, CURL_IPRESOLVE_V4);
    SET(CURLOPT_SOCKOPTFUNCTION, bind_wired);
    SET(CURLOPT_SOCKOPTDATA, &t);
    SET(CURLOPT_NOSIGNAL, 1L);
    SET(CURLOPT_CONNECTTIMEOUT, 4L);
    SET(CURLOPT_TIMEOUT, 8L);
    SET(CURLOPT_HEADER, discovery ? 1L : 0L);
    SET(CURLOPT_WRITEFUNCTION, receive_body);
    SET(CURLOPT_WRITEDATA, &t);
#undef SET
    if (curl_easy_perform(curl) == CURLE_OK &&
        curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &status) == CURLE_OK &&
        (status == 200 || (discovery && status >= 300 && status < 400)))
        result = (int)t.used;
done:
    curl_easy_cleanup(curl);
    return result;
}
