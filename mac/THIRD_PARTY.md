# Üçüncü taraf lisanslar

## AI Limit Tracker

Nabız'daki AI limitleri özelliği (`Sources/Nabiz/AI/`, `Sources/NabizCore/AILimits.swift`, `Sources/NabizCore/AIParse.swift`) Bahadır Nuroğlu'nun AI Limit Tracker uygulamasından sadeleştirilerek uyarlanmıştır (izinle, MIT lisansı).

```
MIT License

Copyright (c) 2026 Bahadır Nuroğlu

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Google Nearby / UKEY2 (Quick Share alma)

`Sources/NabizCore/QuickShare/` ve `Sources/Nabiz/QuickShare/` Quick Share (Nearby Share) alıcısıdır. Protokol yalnız aşağıdaki Apache-2.0 kaynaklardan okunarak elle yazılmıştır; protobuf kodlayıcı da elle yazılmıştır (protoc / swift-protobuf yok). `Sources/NabizCore/QuickShare/proto/` altındaki .proto dosyaları değiştirilmeden, lisans başlıklarıyla kopyalanmıştır ve derlemeye girmez. Testteki SecureMessage test vektörü `SecureMessageSimpleTestVectorTest.java`'dan alınmıştır.

- google/nearby (Apache-2.0, Copyright Google LLC), https://github.com/google/nearby
  - `connections/implementation/proto/offline_wire_formats.proto`, `sharing/proto/wire_format.proto`
  - `connections/implementation/{base_endpoint_channel,base_pcp_handler,encryption_runner,offline_frames,wifi_lan_service_info,p2p_cluster_pcp_handler,outgoing_payload_manager,payload_manager}.cc`, `connections/implementation/mediums/utils.cc`
  - `sharing/{advertisement,share_session,paired_key_verification_runner,incoming_share_session}.cc`, `sharing/certificates/constants.h`
- google/ukey2 (Apache-2.0, Copyright Google LLC), https://github.com/google/ukey2
  - `src/main/proto/{ukey,securemessage,securegcm,device_to_device_messages}.proto`
  - `src/main/cpp/src/securegcm/{ukey2_handshake,d2d_crypto_ops,d2d_connection_context_v1}.cc`, `src/securemessage/src/securemessage/{crypto_ops,crypto_ops_openssl,secure_message_builder,secure_message_parser,public_key_proto_util}.cc`

Apache License 2.0 metni: https://www.apache.org/licenses/LICENSE-2.0
