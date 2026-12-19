// asio::ssl for the 3DS build, which has no OpenSSL. The login server's
// sessions run over a plain TCP socket: the 3DS client and this server are
// one program, so the bytes never leave it, and the client skips TLS for it.
// The handshake succeeds at once; the context's set-up does nothing.
#pragma once

#include <asio.hpp>

#include <string>
#include <system_error>
#include <type_traits>
#include <utility>

namespace asio
{
namespace ssl
{

class context
{
public:
    enum method
    {
        tls,
        tls_client,
        tls_server,
    };

    enum options : long
    {
        default_workarounds         = 1,
        no_sslv2                    = 2,
        no_sslv3                    = 4,
        verify_fail_if_no_peer_cert = 8,
    };

    enum file_format
    {
        asn1,
        pem,
    };

    explicit context(method)
    {
    }

    void set_options(long)
    {
    }

    void set_default_verify_paths()
    {
    }

    void use_rsa_private_key_file(const std::string&, file_format)
    {
    }

    void use_private_key_file(const std::string&, file_format)
    {
    }

    void use_certificate_chain_file(const std::string&)
    {
    }
};

struct stream_base
{
    enum handshake_type
    {
        client,
        server,
    };
};

template <typename NextLayer>
class stream : public stream_base
{
public:
    using next_layer_type   = std::remove_reference_t<NextLayer>;
    using lowest_layer_type = typename next_layer_type::lowest_layer_type;
    using executor_type     = typename next_layer_type::executor_type;

    stream(NextLayer&& next, context&)
    : next_(std::move(next))
    {
    }

    auto get_executor() -> executor_type
    {
        return next_.get_executor();
    }

    auto next_layer() -> next_layer_type&
    {
        return next_;
    }

    auto lowest_layer() -> lowest_layer_type&
    {
        return next_.lowest_layer();
    }

    template <typename Handler>
    void async_handshake(handshake_type, Handler&& handler)
    {
        asio::post(get_executor(), [h = std::forward<Handler>(handler)]() mutable
                   { h(std::error_code{}); });
    }

    template <typename Handler>
    void async_shutdown(Handler&& handler)
    {
        asio::post(get_executor(), [h = std::forward<Handler>(handler)]() mutable
                   { h(std::error_code{}); });
    }

    void shutdown(std::error_code& ec)
    {
        ec = {};
    }

    template <typename Buffers, typename Handler>
    auto async_read_some(const Buffers& buffers, Handler&& handler)
    {
        return next_.async_read_some(buffers, std::forward<Handler>(handler));
    }

    template <typename Buffers, typename Handler>
    auto async_write_some(const Buffers& buffers, Handler&& handler)
    {
        return next_.async_write_some(buffers, std::forward<Handler>(handler));
    }

    template <typename Buffers>
    auto read_some(const Buffers& buffers, std::error_code& ec) -> std::size_t
    {
        return next_.read_some(buffers, ec);
    }

    template <typename Buffers>
    auto write_some(const Buffers& buffers, std::error_code& ec) -> std::size_t
    {
        return next_.write_some(buffers, ec);
    }

private:
    next_layer_type next_;
};

} // namespace ssl
} // namespace asio
