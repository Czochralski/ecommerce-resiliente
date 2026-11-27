package br.com.ecommerce.pagamento.chaos;

import io.micrometer.core.instrument.Counter;
import io.micrometer.core.instrument.MeterRegistry;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.util.concurrent.ThreadLocalRandom;
import java.util.concurrent.atomic.AtomicReference;

/**
 * Injeta falhas (latência, timeout, erro, intermitência) nas operações do serviço.
 * A configuração pode ser trocada em tempo de execução pelo endpoint /chaos.
 */
@Slf4j
@Service
public class ChaosService {

    private final ChaosProperties properties;
    private final MeterRegistry meterRegistry;
    private final AtomicReference<ChaosSettings> atual = new AtomicReference<>();

    public ChaosService(ChaosProperties properties, MeterRegistry meterRegistry) {
        this.properties = properties;
        this.meterRegistry = meterRegistry;
        this.atual.set(normalizar(new ChaosSettings(properties.getMode(), null, null)));
        log.info("Simulação de falhas inicial: {}", atual.get());
    }

    public ChaosSettings consultar() {
        return atual.get();
    }

    public ChaosSettings configurar(ChaosSettings novaConfiguracao) {
        ChaosSettings normalizada = normalizar(novaConfiguracao);
        atual.set(normalizada);
        log.warn(">>> Simulação de falhas ALTERADA: {}", normalizada);
        return normalizada;
    }

    public ChaosSettings resetar() {
        return configurar(new ChaosSettings(ChaosMode.NONE, null, null));
    }

    /**
     * Deve ser chamado no início de cada operação de negócio.
     */
    public void aplicar(String operacao) {
        ChaosSettings s = atual.get();
        switch (s.getMode()) {
            case NONE -> {
                // funcionamento normal
            }
            case LATENCY, TIMEOUT -> {
                registrar(s.getMode());
                log.info("[chaos:{}] {} vai demorar {} ms", s.getMode(), operacao, s.getLatencyMs());
                dormir(s.getLatencyMs());
            }
            case ERROR -> {
                registrar(s.getMode());
                throw new ChaosException("Falha simulada (ERROR) em " + operacao);
            }
            case INTERMITTENT -> {
                if (ThreadLocalRandom.current().nextInt(100) < s.getFailureRate()) {
                    registrar(s.getMode());
                    throw new ChaosException("Falha intermitente simulada em " + operacao);
                }
            }
        }
    }

    private ChaosSettings normalizar(ChaosSettings s) {
        ChaosMode mode = s.getMode() == null ? ChaosMode.NONE : s.getMode();
        long latencia = (s.getLatencyMs() != null && s.getLatencyMs() > 0)
                ? s.getLatencyMs()
                : (mode == ChaosMode.TIMEOUT ? properties.getTimeoutMs() : properties.getLatencyMs());
        int taxa = s.getFailureRate() != null
                ? Math.max(0, Math.min(100, s.getFailureRate()))
                : properties.getFailureRate();
        return new ChaosSettings(mode, latencia, taxa);
    }


    /** PASSO 4: métrica chaos_injecoes_total{mode}, para o Grafana mostrar as falhas injetadas. */
    private void registrar(ChaosMode mode) {
        Counter.builder("chaos.injecoes")
                .description("Quantidade de falhas injetadas pela simulação")
                .tag("mode", mode.name())
                .register(meterRegistry)
                .increment();
    }

    private static void dormir(long ms) {
        try {
            Thread.sleep(ms);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }
}
