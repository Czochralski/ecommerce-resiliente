# ecommerce-resiliente

Rode a demonstração: ./scripts/demo-passo0.sh. No Windows: powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo0.ps1.

1 teste, sistema sem proteção:

O script trava o Pagamento por 60s e dispara 12 pagamentos ao mesmo tempo. A loja tem só 10 threads de propósito, então todas ficam presas. Em seguida ele pede a vitrine, que nem usa o Pagamento, e ela não responde. Isso é a falha em cascata.
