package br.com.ecommerce.entrega.service;

import br.com.ecommerce.entrega.chaos.ChaosService;
import br.com.ecommerce.entrega.model.FreteResponse;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Instant;

@Slf4j
@Service
@RequiredArgsConstructor
public class FreteService {

    private static final String CEP_CENTRO_DISTRIBUICAO = "01001-000";
    private static final BigDecimal VALOR_POR_KG = new BigDecimal("2.50");

    private final ChaosService chaosService;

    public FreteResponse calcular(String cepDestino, double pesoKg) {
        chaosService.aplicar("calcularFrete");

        Tabela tabela = Tabela.porCep(cepDestino);
        BigDecimal valor = tabela.valorBase
                .add(VALOR_POR_KG.multiply(BigDecimal.valueOf(pesoKg)))
                .setScale(2, RoundingMode.HALF_UP);

        FreteResponse response = FreteResponse.builder()
                .cepOrigem(CEP_CENTRO_DISTRIBUICAO)
                .cepDestino(cepDestino)
                .regiao(tabela.regiao)
                .pesoKg(pesoKg)
                .valor(valor)
                .prazoDias(tabela.prazoDias)
                .transportadora(tabela.prazoDias <= 4 ? "Transportadora Expressa" : "Correios")
                .calculadoEm(Instant.now())
                .build();

        log.info("Frete para {} ({} kg): R$ {} em {} dias", cepDestino, pesoKg, valor, tabela.prazoDias);
        return response;
    }

    /** Tabela simplificada pelo primeiro dígito do CEP. */
    private enum Tabela {
        SP("Sudeste (SP)", "12.90", 2),
        RJ_ES_MG("Sudeste (RJ/ES/MG)", "18.90", 4),
        NE_LESTE("Nordeste (BA/SE/PE/AL/PB/RN)", "27.90", 7),
        NORTE_NE("Norte/Nordeste (CE/PI/MA/PA/AM/...)", "32.90", 9),
        CENTRO_OESTE("Centro-Oeste (DF/GO/TO/MT/MS/RO/AC)", "24.90", 6),
        SUL("Sul (PR/SC/RS)", "19.90", 5);

        private final String regiao;
        private final BigDecimal valorBase;
        private final int prazoDias;

        Tabela(String regiao, String valorBase, int prazoDias) {
            this.regiao = regiao;
            this.valorBase = new BigDecimal(valorBase);
            this.prazoDias = prazoDias;
        }

        static Tabela porCep(String cep) {
            return switch (cep.charAt(0)) {
                case '0', '1' -> SP;
                case '2', '3' -> RJ_ES_MG;
                case '4', '5' -> NE_LESTE;
                case '6' -> NORTE_NE;
                case '7' -> CENTRO_OESTE;
                default -> SUL;
            };
        }
    }
}
